import Dispatch
import Foundation
import ImageViewerCore
import Synchronization

/// Errors surfaced by `FileCommandExecutor` when a volume stalls or saturates.
public enum FileCommandError: Error, Equatable, Sendable {
    /// Waiting ended at the timeout deadline while the underlying OS call had not yet returned.
    case timedOutUnverified
    /// The target volume or global standing-call cap was reached; the call was rejected immediately.
    case tooManyWaiting
}

/// Bounded off-main-actor executor for potentially blocking filesystem commands.
///
/// Keyed by `volumeKey: String` so callers can scope concurrency per volume without depending
/// on a specific lock-key type. Blocking work runs on a dedicated concurrent `DispatchQueue`
/// so kernel-stalled syscalls never starve the Swift concurrency cooperative thread pool.
///
/// When a call times out, the caller immediately receives `FileCommandError.timedOutUnverified`,
/// while the standing slot remains occupied until the underlying OS call actually returns.
public final class FileCommandExecutor: @unchecked Sendable {
    public static let maxStandingPerVolume = 8
    public static let maxStandingGlobal = 16
    public static let defaultTimeout: Duration = .seconds(30)

    private struct StandingState {
        var byVolume: [String: Int] = [:]
        var total: Int = 0
    }

    private final class ResumeGuard<T: Sendable>: Sendable {
        private let continuation = Mutex<CheckedContinuation<T, any Error>?>(nil)

        func install(_ continuation: CheckedContinuation<T, any Error>) {
            self.continuation.withLock { $0 = continuation }
        }

        var hasResumed: Bool {
            continuation.withLock { $0 == nil }
        }

        func resume(with result: Result<T, any Error>) {
            let pending = continuation.withLock { slot -> CheckedContinuation<T, any Error>? in
                let value = slot
                slot = nil
                return value
            }
            pending?.resume(with: result)
        }
    }

    private let clock: any MonotonicClock
    private let clockLock = NSLock()
    private let defaultTimeout: Duration
    private let sleep: @Sendable (Duration) async throws -> Void
    private let state = Mutex<StandingState>(StandingState())
    private let queue = DispatchQueue(
        label: "com.imageviewer.file-command-executor",
        qos: .userInitiated,
        attributes: .concurrent
    )

    public init(
        clock: MonotonicClock = SystemMonotonicClock(),
        timeout: Duration = FileCommandExecutor.defaultTimeout,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.clock = clock
        self.defaultTimeout = timeout
        self.sleep = sleep
    }

    /// Number of unreturned OS calls currently standing on `volumeKey`.
    public func standingCount(on volumeKey: String) -> Int {
        state.withLock { $0.byVolume[volumeKey, default: 0] }
    }

    /// Total number of unreturned OS calls currently standing across all volumes.
    public var totalStandingCount: Int {
        state.withLock { $0.total }
    }

    /// Runs `operation` on a dedicated background worker thread, bounded by `timeout`
    /// and the per-volume / global standing-call limits.
    public func run<T: Sendable>(
        volumeKey: VolumeLockKey,
        timeout: Duration? = nil,
        _ operation: @escaping @Sendable () throws -> T
    ) async throws -> T {
        let keyString: String
        if let fsID = volumeKey.fsID {
            keyString = "\(volumeKey.mountPath)|\(fsID.val0):\(fsID.val1)"
        } else {
            keyString = "\(volumeKey.mountPath)|unknown"
        }
        return try await run(volumeKey: keyString, timeout: timeout, operation)
    }

    /// Runs `operation` on a dedicated background worker thread, bounded by `timeout`
    /// and the per-volume / global standing-call limits.
    public func run<T: Sendable>(
        volumeKey: String,
        timeout: Duration? = nil,
        _ operation: @escaping @Sendable () throws -> T
    ) async throws -> T {
        try reserveSlot(on: volumeKey)

        let effectiveTimeout = timeout ?? defaultTimeout
        let deadline = clockNow().advanced(by: effectiveTimeout)
        let guardBox = ResumeGuard<T>()
        let timeoutTaskBox = Mutex<Task<Void, Never>?>(nil)

        return try await withCheckedThrowingContinuation { continuation in
            guardBox.install(continuation)

            let timeoutTask = Task { [weak self] in
                guard let self else { return }
                while !Task.isCancelled && !guardBox.hasResumed {
                    let before = self.clockNow()
                    if before >= deadline {
                        guardBox.resume(with: .failure(FileCommandError.timedOutUnverified))
                        return
                    }
                    let remaining = before.duration(to: deadline)
                    do {
                        try await self.sleep(remaining)
                    } catch {
                        return
                    }
                    if Task.isCancelled || guardBox.hasResumed {
                        return
                    }
                    let after = self.clockNow()
                    if after >= deadline {
                        guardBox.resume(with: .failure(FileCommandError.timedOutUnverified))
                        return
                    }
                    if after <= before {
                        await Task.yield()
                    }
                }
            }
            timeoutTaskBox.withLock { $0 = timeoutTask }

            queue.async { [weak self] in
                let result = Result { try operation() }
                timeoutTaskBox.withLock { task in
                    task?.cancel()
                    task = nil
                }
                self?.releaseSlot(on: volumeKey)
                guardBox.resume(with: result)
            }
        }
    }

    private func clockNow() -> ContinuousClock.Instant {
        clockLock.lock()
        defer { clockLock.unlock() }
        return clock.now()
    }

    private func reserveSlot(on volumeKey: String) throws {
        let reserved = state.withLock { state -> Bool in
            let current = state.byVolume[volumeKey, default: 0]
            guard current < Self.maxStandingPerVolume,
                  state.total < Self.maxStandingGlobal else {
                return false
            }
            state.byVolume[volumeKey] = current + 1
            state.total += 1
            return true
        }
        if !reserved {
            throw FileCommandError.tooManyWaiting
        }
    }

    private func releaseSlot(on volumeKey: String) {
        state.withLock { state in
            let current = state.byVolume[volumeKey, default: 0]
            if current <= 1 {
                state.byVolume.removeValue(forKey: volumeKey)
            } else {
                state.byVolume[volumeKey] = current - 1
            }
            state.total = max(0, state.total - 1)
        }
    }
}
