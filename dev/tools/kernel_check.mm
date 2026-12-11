// Checks what the system's Metal compiler takes, without a model: first the
// language features the kernels lean on, each in a probe of its own, then every
// kernel source in build/kernels as the engine compiles them at startup
// (runtime/metal/SourceLibrary.hpp). make kernel-check builds and runs it.
//
//     build/kernel-check [KERNELS_DIR]

#include "metal/SourceLibrary.hpp"

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

#include <algorithm>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <map>
#include <utility>
#include <vector>
#include <exception>
#include <string>

namespace {

struct Probe {
  const char *name;
  const char *body;  // statements of a kernel with `device float *o`
  const char *scope = "";  // declarations before it
};

const Probe kProbes[] = {
    {"bfloat", "bfloat b = bfloat(o[0]); o[0] = float(b * b);"},
    {"simdgroup_float8x8", "simdgroup_float8x8 a(1.0f), c; simdgroup_multiply_accumulate(c, a, a, c); "
                           "simdgroup_store(c, o, 8);"},
    {"simdgroup_half8x8", "simdgroup_half8x8 a(half(1)); simdgroup_float8x8 c(0.0f); "
                          "simdgroup_multiply_accumulate(c, a, a, c); simdgroup_store(c, o, 8);"},
    {"lambda", "auto twice = [](float x) { return 2 * x; }; o[0] = twice(o[0]);"},
    {"capturing lambda", "float k = o[1]; auto add = [&](float x) { return x + k; }; o[0] = add(o[0]);"},
    {"generic lambda", "auto id = [&](auto x) { return x; }; o[0] = id(o[0]) + float(id(1u));"},
    {"always_inline lambda", "auto f = [&](uint s) __attribute__((always_inline)) { o[s] += 1; }; f(0);"},
    {"if constexpr", "if constexpr (sizeof(float) == 4) o[0] = 1; else o[0] = 2;"},
    {"fold expression", "o[0] = sum3(1.0f, 2.0f, 3.0f);",
     "template <class... T> float sum3(T... t) { return (t + ... + 0.0f); }"},
    {"static_assert without message", "static_assert(sizeof(float) == 4); o[0] = 0;"},
    {"pragma clang fp reassociate", "\n#pragma clang fp reassociate(off)\n o[0] = o[1] + o[2];"},
    // The split reductions' memory model (kernels/common/split_reduce.h).
    {"coherent(device) pointer", "store1(reinterpret_cast<device coherent(device) float *>(o));",
     "inline void store1(device coherent(device) float *p) { p[0] = 1; }"},
    {"device fence seq_cst", "atomic_thread_fence(mem_flags::mem_device, memory_order_seq_cst, thread_scope_device); o[0] = 0;"},
    {"threadgroup atomic_uint", "threadgroup atomic_uint a; atomic_store_explicit(&a, 0u, memory_order_relaxed); "
                                "o[0] = float(atomic_load_explicit(&a, memory_order_relaxed));"},
    {"device atomic_float", "atomic_fetch_add_explicit((device atomic_float *)o, 1.0f, memory_order_relaxed);"},
    {"as_type<bfloat4>", "uint2 u = as_type<uint2>(float2(o[0], o[1])); o[0] = float4(as_type<bfloat4>(u)).x;"},
    {"numeric_limits<float>", "o[0] = -numeric_limits<float>::infinity();"},
    // What a rewrite of the lambdas could use instead.
    {"local struct functor", "struct F { float k; float operator()(float x) const { return x + k; } }; "
                             "F f{o[1]}; o[0] = f(o[0]);"},
    {"thread reference member", "float v = o[0]; R r{v}; r.bump(); o[0] = v;",
     "struct R { thread float &x; void bump() { x += 1; } };"},
    {"functor template argument", "o[0] = apply(Twice(), o[0]);",
     "struct Twice { template <class T> T operator()(T x) const { return 2 * x; } };\n"
     "template <class Fn> float apply(Fn fn, float x) { return fn(x); }"},
    {"statement expression", "o[0] = ({ float t = o[1]; t * 2; });"},
};

std::string firstLine(NSError *error) {
  if (!error) return "unknown error";
  std::string text = error.localizedDescription.UTF8String;
  const size_t at = text.find("error:");
  if (at != std::string::npos) text = text.substr(at);
  return text.substr(0, text.find('\n'));
}

} // namespace

int main(int argc, char **argv) {
  @autoreleasepool {
    const std::string kernels = argc > 1 ? argv[1] : "build/kernels";
    id<MTLDevice> device = splash::metal::systemDevice();
    if (!device) {
      std::fprintf(stderr, "no Metal device (MTLCopyAllDevices found %lu)\n",
                   (unsigned long)MTLCopyAllDevices().count);
      return 1;
    }
    const NSOperatingSystemVersion os = NSProcessInfo.processInfo.operatingSystemVersion;
    std::printf("%s, macOS %ld.%ld.%ld, Apple7 family: %s\n\n", device.name.UTF8String, long(os.majorVersion),
                long(os.minorVersion), long(os.patchVersion),
                [device supportsFamily:MTLGPUFamilyApple7] ? "yes" : "no");

    // A probe's FAIL is information (macOS 14 has no lambdas, for one; the kernels do without them): the exit status
    // is the kernel sources'.
    std::printf("Language probes (newest Metal language the system has):\n");
    for (const Probe &probe : kProbes) {
      NSString *source = [NSString
          stringWithFormat:@"#include <metal_stdlib>\nusing namespace metal;\n%s\n"
                           @"kernel void probe(device float *o [[buffer(0)]]) {\n%s\n}\n",
                           probe.scope, probe.body];
      NSError *error = nil;
      id<MTLLibrary> library = [device newLibraryWithSource:source options:[MTLCompileOptions new] error:&error];
      std::printf("  %-32s %s\n", probe.name, library ? "ok" : ("FAIL  " + firstLine(error)).c_str());
    }

    std::printf("\nKernel sources (%s):\n", kernels.c_str());
    bool sourcesFailed = false;
    try {
      splash::metal::SourceLibraryReport report;
      id<MTLLibrary> library = splash::metal::compileSourceLibrary(device, kernels, report);
      std::printf("  %zu compiled, %zu failed, %lu kernels, %.1f s\n", report.compiled, report.failures.size(),
                  (unsigned long)library.functionNames.count, report.seconds);
      sourcesFailed = !report.failures.empty();
      for (const std::string &failure : report.failures) std::printf("  FAIL  %s\n", failure.c_str());
      if (!report.failures.empty()) std::printf("  (full compiler output: %s/**/*.log)\n", kernels.c_str());
      // Every distinct error in every log, most frequent first: the compiler stops a source at its first errors, so
      // the first ones per source hide the rest.
      std::map<std::string, int> errors;
      for (const auto &entry : std::filesystem::recursive_directory_iterator(kernels)) {
        if (entry.path().extension() != ".log") continue;
        std::ifstream log(entry.path());
        for (std::string line; std::getline(log, line);) {
          const size_t at = line.find("error: ");
          if (at != std::string::npos) ++errors[line.substr(at + 7)];
        }
      }
      std::vector<std::pair<int, std::string>> ranked;
      for (const auto &[message, count] : errors) ranked.emplace_back(count, message);
      std::sort(ranked.rbegin(), ranked.rend());
      if (!ranked.empty()) std::printf("\nDistinct errors in the logs (%zu):\n", ranked.size());
      for (const auto &[count, message] : ranked) std::printf("  %4d  %s\n", count, message.c_str());
    } catch (const std::exception &error) {
      std::printf("  %s\n", error.what());
      return 1;
    }
    return sourcesFailed ? 2 : 0;
  }
}
