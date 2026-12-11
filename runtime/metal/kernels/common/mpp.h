#pragma once

// MetalPerformancePrimitives (MPP) ships with Metal 4 (macOS 26). Below it the
// kernels compile without MPP at startup (runtime/metal/SourceLibrary.hpp):
// SPLASH_MPP is 0 and the MPP tiles are left out, so their kernels are missing
// from the library. Apple7/8 (M1, M2) run the simdgroup-matrix tiles instead.
#if __has_include(<MetalPerformancePrimitives/MetalPerformancePrimitives.h>)
#include <MetalPerformancePrimitives/MetalPerformancePrimitives.h>
#define SPLASH_MPP 1
#else
#define SPLASH_MPP 0
#endif
