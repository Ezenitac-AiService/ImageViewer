import Darwin
import Foundation

/// Scales a spec budget for environments that cannot measure it: sanitizer builds (instrumented,
/// ~10x slower) and shared CI runners. The spec figure applies to local, uninstrumented runs;
/// every test prints the measured value so regressions stay visible everywhere.
enum PerfBudget {
    static var isSanitized: Bool {
        let handle = dlopen(nil, RTLD_NOW)
        defer { dlclose(handle) }
        return dlsym(handle, "__tsan_init") != nil || dlsym(handle, "__asan_init") != nil
    }

    static var isCI: Bool { ProcessInfo.processInfo.environment["CI"] != nil }

    static func scaled(_ budget: Duration) -> Duration {
        if isSanitized { return budget * 10 }
        if isCI { return budget * 3 }
        return budget
    }
}
