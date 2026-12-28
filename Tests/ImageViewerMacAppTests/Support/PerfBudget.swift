import Darwin
import Foundation
import Testing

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

    static func scaled(_ bytes: Int) -> Int {
        isSanitized ? bytes * 10 : bytes
    }

    /// Prints one measured value for the record of the local full run (`packaging/verify/local-check.py`).
    /// Call it before the check of the limit, so that a missed limit leaves its value as well.
    static func report(_ name: String, _ measured: Duration, limit: Duration, attempt: Int = 1) {
        report(name, measured / .milliseconds(1), limit: limit / .milliseconds(1), unit: "ms", attempt: attempt)
    }

    static func report(_ name: String, _ measured: Double, limit: Double, unit: String, attempt: Int = 1) {
        print("PERF | \(testID) | \(name) | \(measured) | \(limit) | \(unit) | \(attempt)")
    }

    /// For a test of a timing suite that measures nothing of the app.
    static func reportNothing(_ reason: String) { print("PERF | \(testID) | none | \(reason)") }

    /// As `swift test list` names it: `Module.Suite/test()`.
    private static var testID: String {
        guard let id = Test.current?.id else { return "unknown" }
        // The description ends with the place in the source: `/File.swift:1:2`.
        return "\(id)".split(separator: "/").dropLast().joined(separator: "/")
    }
}
