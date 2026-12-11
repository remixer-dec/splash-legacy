#pragma once

#import <Metal/Metal.h>

#include <string>
#include <vector>

namespace splash::metal {

// Kernels the system's Metal compiler builds at startup, where no metallib was
// built: the Command Line Tools have no Metal compiler, and macOS has one of its
// own. The sources are those dev/tools/metal_bundle.py writes (build/kernels),
// each with its headers inlined, and each compiles into a library of its own,
// at the newest Metal language the system has: a source that does not compile
// (an MPP tile below macOS 26) costs only its kernels, which a pipeline then
// reports missing by name. A failed source's diagnostics go to its .log beside
// it.
//
// The result stands in for one MTLLibrary for the calls the backend makes of
// one (newFunctionWithName:, newFunctionWithName:constantValues:error: and
// functionNames), each answered by the library that holds the function.
struct SourceLibraryReport {
  size_t compiled = 0;
  // Each failed source, as "path: first error".
  std::vector<std::string> failures;
  double seconds = 0;
};

// The system's default Metal device, or its first one: before macOS 26 a
// command-line program gets no default device unless it links CoreGraphics.
[[nodiscard]] id<MTLDevice> systemDevice();

[[nodiscard]] id<MTLLibrary> compileSourceLibrary(id<MTLDevice> device, const std::string &directory,
                                                  SourceLibraryReport &report);

} // namespace splash::metal
