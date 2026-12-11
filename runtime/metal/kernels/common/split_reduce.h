#pragma once
#include <metal_stdlib>
using namespace metal;

// Cross-threadgroup reduction of a K split, shared by the split decode
// kernels. Each of the `splits` threadgroups of one output tile stores its
// fp32 partials, in its kernel's own layout, through a device
// SPLASH_COHERENT pointer (split_store) and then arrives at the tile's
// counter. The last one to arrive adds the splits in split order, its own from
// registers and the others' through split_load, and returns the counter to
// zero for the next dispatch. The result does not depend on scheduling, and no
// threadgroup waits for another.
//
// Metal 3.2 (macOS 15) orders these with coherent(device) pointers and
// device-scope fences. Metal 3.1 (macOS 14) has neither: there the partials go
// through relaxed device atomics, which the GPU serves from its shared cache,
// never from a core's own, and a barrier's device flag holds a threadgroup's
// arrival until its stores have completed.
#if __METAL_VERSION__ >= 320
#define SPLASH_COHERENT coherent(device)
#define SPLASH_SCOPED_FENCES 1
#else
#define SPLASH_COHERENT
#define SPLASH_SCOPED_FENCES 0
#endif

// Another threadgroup's store, and a store for another threadgroup to load.
#if SPLASH_SCOPED_FENCES
template <typename T> inline T split_load(device SPLASH_COHERENT const T *p) { return *p; }
template <typename T> inline void split_store(device SPLASH_COHERENT T *p, T v) { *p = v; }
#else
inline float split_load(device const float *p) {
  return as_type<float>(atomic_load_explicit((device atomic_uint *)p, memory_order_relaxed));
}
inline float4 split_load(device const float4 *p) {
  device const float *f = (device const float *)p;
  return float4(split_load(f), split_load(f + 1), split_load(f + 2), split_load(f + 3));
}
// Four bf16 values, as two words.
inline bfloat4 split_load(device const bfloat4 *p) {
  device atomic_uint *w = (device atomic_uint *)p;
  return as_type<bfloat4>(uint2(atomic_load_explicit(w, memory_order_relaxed),
                                atomic_load_explicit(w + 1, memory_order_relaxed)));
}
inline void split_store(device float *p, float v) {
  atomic_store_explicit((device atomic_uint *)p, as_type<uint>(v), memory_order_relaxed);
}
inline void split_store(device float4 *p, float4 v) {
  device float *f = (device float *)p;
  for (ushort i = 0; i < 4; ++i) split_store(f + i, v[i]);
}
#endif

// True in every thread of the threadgroup that arrives last. A store reaches
// another threadgroup's load only between two device-scope fences, the
// storing thread's after it and the loading thread's before it: a fence
// orders the accesses of the thread that runs it, and a barrier's memory
// flags those of its own threadgroup alone. So every thread fences its
// partials, the first barrier holds thread zero's arrival until all have,
// and every thread of the threadgroup whose arrival counted all the others
// fences again before it reads theirs. With no fence, half of 8e10 reads of
// another split's partials were of an earlier dispatch's (32-core M5 Max,
// tiles of 32 to 128 threads in 2 and 8 splits); with these, none, as with
// thread zero's alone, which Metal does not promise the other threads.
inline bool split_arrive_last(device atomic_uint *counter, uint splits,
                              uint thread_index, threadgroup uint *arrival) {
#if SPLASH_SCOPED_FENCES
  atomic_thread_fence(mem_flags::mem_device, memory_order_seq_cst,
                      thread_scope_device);
  threadgroup_barrier(mem_flags::mem_none);
#else
  threadgroup_barrier(mem_flags::mem_device);
#endif
  if (thread_index == 0)
    *arrival = atomic_fetch_add_explicit(counter, 1u, memory_order_relaxed);
  threadgroup_barrier(mem_flags::mem_threadgroup);
  if (*arrival != splits - 1)
    return false;
#if SPLASH_SCOPED_FENCES
  atomic_thread_fence(mem_flags::mem_device, memory_order_seq_cst,
                      thread_scope_device);
#endif
  return true;
}

// split_arrive_last for a threadgroup of which one simdgroup alone stores the partials and arrives, the others having
// returned (the column tile, kernels/decode/linear_gguf_column.metal): the same fences around the arrival, the
// simdgroup's barrier for the threadgroup's, and lane 0's arrival broadcast to the simdgroup.
inline bool split_arrive_last_simdgroup(device atomic_uint *counter, uint splits, uint lane) {
#if SPLASH_SCOPED_FENCES
  atomic_thread_fence(mem_flags::mem_device, memory_order_seq_cst,
                      thread_scope_device);
  simdgroup_barrier(mem_flags::mem_none);
#else
  simdgroup_barrier(mem_flags::mem_device);
#endif
  uint arrival = 0;
  if (lane == 0)
    arrival = atomic_fetch_add_explicit(counter, 1u, memory_order_relaxed);
  if (simd_broadcast(arrival, 0) != splits - 1)
    return false;
#if SPLASH_SCOPED_FENCES
  atomic_thread_fence(mem_flags::mem_device, memory_order_seq_cst,
                      thread_scope_device);
#endif
  return true;
}

// The splits' partials added in split order: `own` for split `self`,
// `partial(s)` for every other split s.
template <typename T, typename Partial>
inline T split_sum(T own, uint self, uint splits, Partial partial) {
#pragma clang fp reassociate(off)
  T total = T(0);
  for (uint s = 0; s < splits; ++s)
    total += s == self ? own : partial(s);
  return total;
}
// split_sum of partials `stride` apart: split s's at first + s * stride.
inline float split_sum_strided(float own, uint self, uint splits, device SPLASH_COHERENT const float *first,
                               ulong stride) {
#pragma clang fp reassociate(off)
  float total = 0.0f;
  for (uint s = 0; s < splits; ++s)
    total += s == self ? own : split_load(first + s * stride);
  return total;
}

// Returns the tile's counter to zero; called by the reducing threadgroup.
inline void split_release(device atomic_uint *counter, uint thread_index) {
  if (thread_index == 0)
    atomic_store_explicit(counter, 0u, memory_order_relaxed);
}

// Element callbacks (row, column, v) of a split tile: PartialWrite stores a split's partial at at[row * row_stride +
// column]; SplitReduceWrite hands write(row, column, sum) the splits' sum of the element, the other splits' partials
// at first[row * row_stride + column + s * split_stride].
struct PartialWrite {
  device SPLASH_COHERENT float *at;
  ulong row_stride;
  void operator()(uint row, uint column, float v) const { split_store(at + row * row_stride + column, v); }
};
template <class Write> struct SplitReduceWrite {
  Write write;
  device SPLASH_COHERENT const float *first;
  ulong row_stride, split_stride;
  uint split, splits;
  void operator()(uint row, uint column, float v) const {
    write(row, column, split_sum_strided(v, split, splits, first + row * row_stride + column, split_stride));
  }
};
