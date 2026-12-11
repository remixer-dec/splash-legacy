#include "SourceLibrary.hpp"

#include "MetalBackend.hpp"

#include <dispatch/dispatch.h>

#include <algorithm>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <sstream>

@interface SplashSourceLibrary : NSObject
- (instancetype)initWithLibraries:(NSArray<id<MTLLibrary>> *)libraries;
@property(nonatomic, readonly) NSArray<NSString *> *functionNames;
- (id<MTLFunction>)newFunctionWithName:(NSString *)name;
- (id<MTLFunction>)newFunctionWithName:(NSString *)name
                                 constantValues:(MTLFunctionConstantValues *)values
                                          error:(NSError **)error;
@end

@implementation SplashSourceLibrary {
  NSArray<id<MTLLibrary>> *_libraries;
  // Each function's library: the first source, in path order, that has it.
  NSDictionary<NSString *, id<MTLLibrary>> *_owners;
}

- (instancetype)initWithLibraries:(NSArray<id<MTLLibrary>> *)libraries {
  if ((self = [super init])) {
    _libraries = libraries;
    NSMutableDictionary<NSString *, id<MTLLibrary>> *owners = [NSMutableDictionary dictionary];
    for (id<MTLLibrary> library in libraries)
      for (NSString *name in library.functionNames)
        if (!owners[name]) owners[name] = library;
    _owners = owners;
    _functionNames = owners.allKeys;
  }
  return self;
}

- (id<MTLFunction>)newFunctionWithName:(NSString *)name {
  return [_owners[name] newFunctionWithName:name];
}

- (id<MTLFunction>)newFunctionWithName:(NSString *)name
                        constantValues:(MTLFunctionConstantValues *)values
                                 error:(NSError **)error {
  id<MTLLibrary> owner = _owners[name];
  if (!owner) {
    if (error)
      *error = [NSError errorWithDomain:MTLLibraryErrorDomain
                                   code:MTLLibraryErrorFunctionNotFound
                               userInfo:@{NSLocalizedDescriptionKey : [NSString
                                            stringWithFormat:@"no kernel source built %@", name]}];
    return nil;
  }
  return [owner newFunctionWithName:name constantValues:values error:error];
}

// Any other call a library takes goes to the first one.
- (id)forwardingTargetForSelector:(SEL)selector {
  (void)selector;
  return _libraries.firstObject;
}

@end

namespace splash::metal {
namespace {

// The first line of the compiler's message that names an error.
std::string firstError(const std::string &message) {
  std::istringstream lines(message);
  for (std::string line; std::getline(lines, line);)
    if (line.find("error:") != std::string::npos) return line;
  return message.substr(0, message.find('\n'));
}

} // namespace

id<MTLDevice> systemDevice() {
  if (id<MTLDevice> device = MTLCreateSystemDefaultDevice()) return device;
  return MTLCopyAllDevices().firstObject;
}

id<MTLLibrary> compileSourceLibrary(id<MTLDevice> device, const std::string &directory,
                                    SourceLibraryReport &report) {
  namespace fs = std::filesystem;
  const auto started = std::chrono::steady_clock::now();
  std::vector<fs::path> sources;
  for (const auto &entry : fs::recursive_directory_iterator(directory))
    if (entry.is_regular_file() && entry.path().extension() == ".metal") sources.push_back(entry.path());
  std::sort(sources.begin(), sources.end());
  if (sources.empty()) throw MetalBackendError("no kernel sources in " + directory);

  MTLCompileOptions *options = [MTLCompileOptions new];
  options.preprocessorMacros = @{@"SPLASH_RUNTIME_METAL" : @1};
  std::vector<id<MTLLibrary>> libraries(sources.size());
  std::vector<std::string> errors(sources.size());
  // The device compiles sources on any thread; these compile side by side.
  id<MTLLibrary> __strong *built = libraries.data();
  std::string *failed = errors.data();
  const fs::path *paths = sources.data();
  dispatch_apply(sources.size(), DISPATCH_APPLY_AUTO, ^(size_t index) {
    @autoreleasepool {
      NSError *error = nil;
      NSString *path = @(paths[index].c_str());
      NSString *source = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:&error];
      id<MTLLibrary> library = source ? [device newLibraryWithSource:source options:options error:&error] : nil;
      if (library) {
        built[index] = library;
        return;
      }
      const std::string message = error ? error.localizedDescription.UTF8String : "unknown error";
      failed[index] = firstError(message);
      fs::path log = paths[index];
      std::ofstream(log.replace_extension(".log")) << message << '\n';
    }
  });

  NSMutableArray<id<MTLLibrary>> *compiled = [NSMutableArray array];
  for (size_t index = 0; index < sources.size(); ++index) {
    if (libraries[index]) {
      [compiled addObject:libraries[index]];
      std::error_code ignored;
      fs::remove(fs::path(sources[index]).replace_extension(".log"), ignored);
    } else {
      report.failures.push_back(fs::relative(sources[index], directory).string() + ": " + errors[index]);
    }
  }
  report.compiled = compiled.count;
  report.seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - started).count();
  if (!compiled.count) throw MetalBackendError("no kernel source in " + directory + " compiled");
  return (id<MTLLibrary>)[[SplashSourceLibrary alloc] initWithLibraries:compiled];
}

} // namespace splash::metal
