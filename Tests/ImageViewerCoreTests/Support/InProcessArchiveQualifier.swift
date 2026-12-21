import Foundation
@testable import ImageViewerCore

/// Test-only `ArchiveQualifying` conformer (contract C3): runs the real `ZipArchiveReader`
/// in-process on real fixture bytes. Production uses `XPCArchiveQualifier` exclusively.
final class InProcessArchiveQualifier: ArchiveQualifying, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [String: Int] = [:]

    func callCount(for url: URL) -> Int {
        lock.withLock { _calls[url.lastPathComponent, default: 0] }
    }

    func qualify(archiveURL: URL) async -> ArchiveQualification {
        lock.withLock { _calls[archiveURL.lastPathComponent, default: 0] += 1 }
        guard let handle = try? FileHandle(forReadingFrom: archiveURL) else { return .corrupt }
        defer { try? handle.close() }
        do {
            let index = try ZipArchiveReader.indexArchive(fileHandle: handle)
            if index.entries.isEmpty { return .empty }
            return index.hasEncryptedEntries ? .encrypted : .hasImages
        } catch ArchiveError.emptyArchive {
            return .empty
        } catch {
            return .corrupt
        }
    }
}

/// Test-only `MonotonicClock` driven by explicit advances of real `Duration` values.
final class SteppingClock: MonotonicClock {
    private let origin = ContinuousClock.now
    private(set) var offset: Duration = .zero

    func now() -> ContinuousClock.Instant { origin.advanced(by: offset) }
    func advance(by duration: Duration) { offset += duration }
}
