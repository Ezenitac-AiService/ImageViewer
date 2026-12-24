import Darwin
import Foundation

/// Widens a time limit of the spec for sanitizer builds only, because these tools slow the app down about 10 times.
/// There is no wider limit for CI: timing tests do not run there (Constitution v6.0.0).
enum PerfBudget {
    static var isSanitized: Bool {
        let handle = dlopen(nil, RTLD_NOW)
        defer { dlclose(handle) }
        return dlsym(handle, "__tsan_init") != nil || dlsym(handle, "__asan_init") != nil
    }

    static func scaled(_ budget: Duration) -> Duration {
        isSanitized ? budget * 10 : budget
    }
}
