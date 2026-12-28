import Foundation
import ImageViewerCore

/// Bounded FIFO worker pool backed by OS `Thread`s so blocked filesystem/bookmark calls
/// never create an unbounded number of threads (`027` SC-003).
final class PlaceWorkerPool: @unchecked Sendable {
    private let name: String
    private let maxWorkers: Int
    private let qualityOfService: QualityOfService
    private let idleTimeout: TimeInterval
    private let condition = NSCondition()
    private var queue: [@Sendable () -> Void] = []
    private var workerCount = 0

    init(
        name: String,
        maxWorkers: Int,
        qualityOfService: QualityOfService = .userInitiated,
        idleTimeout: TimeInterval = 0.5
    ) {
        self.name = name
        self.maxWorkers = max(1, maxWorkers)
        self.qualityOfService = qualityOfService
        self.idleTimeout = idleTimeout
    }

    func submit(_ work: @escaping @Sendable () -> Void) {
        condition.lock()
        queue.append(work)
        let shouldSpawn = workerCount < maxWorkers
        if shouldSpawn {
            workerCount += 1
        }
        condition.signal()
        condition.unlock()

        if shouldSpawn {
            let thread = Thread { [self] in
                self.workerLoop()
            }
            thread.name = name
            thread.qualityOfService = qualityOfService
            thread.start()
        }
    }

    private func workerLoop() {
        while true {
            condition.lock()
            if queue.isEmpty {
                let deadline = Date(timeIntervalSinceNow: idleTimeout)
                while queue.isEmpty {
                    if !condition.wait(until: deadline) {
                        workerCount -= 1
                        condition.unlock()
                        return
                    }
                }
            }
            let work = queue.removeFirst()
            condition.unlock()
            work()
        }
    }
}

/// Both bookmarks made once for one access to a place (`027` T061, contract C4):
/// - `forReader`: plain bookmark handed to `FileReaderService.xpc`
/// - `saved`: security-scoped bookmark kept for restoring or favorites
public final class PlaceAccess: Sendable {
    /// Bounded worker pool shared by bookmark creation calls (`027` SC-003).
    private static let bookmarkPool = PlaceWorkerPool(
        name: "PlaceAccess bookmark",
        maxWorkers: 2,
        qualityOfService: .userInitiated
    )

    static func runBookmarkWork(_ work: @escaping @Sendable () -> Void) {
        bookmarkPool.submit(work)
    }

    public let forReader: Data
    public let saved: Data?

    public init(forReader: Data, saved: Data?) {
        self.forReader = forReader
        self.saved = saved
    }

    /// Creates both bookmarks off the main actor on a bounded worker pool, before the first question to the reader.
    /// If creating either bookmark fails, nothing is held and `ViewerError` is thrown.
    /// When `savedBookmark` is already provided (for example, a restored tab from the last run), it is preserved
    /// without creating a new security-scoped bookmark.
    public static func make(
        for url: URL,
        savedBookmark: Data? = nil,
        createPlain: @escaping @Sendable (URL) throws -> Data = {
            try $0.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        },
        createSaved: @escaping @Sendable (URL) throws -> Data = {
            try MacBookmarkStore().createBookmark(for: $0)
        }
    ) async throws -> PlaceAccess {
        try await withCheckedThrowingContinuation { continuation in
            bookmarkPool.submit {
                do {
                    let readerBookmark = try createPlain(url)
                    let saved: Data = if let savedBookmark {
                        savedBookmark
                    } else {
                        try createSaved(url)
                    }
                    continuation.resume(returning: PlaceAccess(forReader: readerBookmark, saved: saved))
                } catch let error as ViewerError {
                    continuation.resume(throwing: error)
                } catch {
                    continuation.resume(throwing: ViewerError.sandboxAccessDenied)
                }
            }
        }
    }
}
