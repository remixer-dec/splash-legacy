#pragma once
#include <metal_stdlib>
using namespace metal;

// Callables for the kernels' callback parameters. The Metal language of macOS 14 (MSL 3.1) has no lambdas, so what a
// lambda captured, a callable here holds: values by value, a thread's registers through a thread reference or
// pointer. Each inlines as the lambda did. A callable that takes a format type is a template's member, which a class
// local to a function may not have, so those stand at namespace scope beside their kernels.

// A decoded group's chunks (dequant32_chunks' sink) into a thread's registers: chunk c's lo at v[c], its hi at
// v[4 + c].
struct ChunkRegisters {
  thread half4 *v;
  __attribute__((always_inline)) void operator()(ushort c, half4 lo, half4 hi) const {
    v[c] = lo;
    v[4 + c] = hi;
  }
};

// Row r of a matrix of rows `stride` elements apart.
template <typename T> struct RowsOf {
  device const T *x;
  ulong stride;
  device const T *operator()(uint r) const { return x + ulong(r) * stride; }
};

// write(row0 + row, column0 + column, v): an element callback at an offset.
template <class Write> struct OffsetWrite {
  Write write;
  uint row0, column0;
  __attribute__((always_inline)) void operator()(uint row, uint column, float v) const {
    write(row0 + row, column0 + column, v);
  }
};

// write(row, column, v) for rows below `live` alone.
template <class Write> struct LiveRowsWrite {
  Write write;
  uint live;
  __attribute__((always_inline)) void operator()(uint row, uint column, float v) const {
    if (row < live) write(row, column, v);
  }
};

// A causal window's row t of one column: t >= 0 a row of the sequence, t < 0 one of the state rows before it, the
// last of them at -1; as T.
template <typename T> struct WindowAt {
  device const bfloat *sequence;
  ulong sequence_stride, sequence_column;
  device const bfloat *state;
  int state_rows;
  ulong state_stride, state_column;
  T operator()(int t) const {
    return t >= 0 ? T(sequence[ulong(t) * sequence_stride + sequence_column])
                  : T(state[ulong(state_rows + t) * state_stride + state_column]);
  }
};
