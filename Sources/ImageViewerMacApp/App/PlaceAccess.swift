import Foundation
import ImageViewerCore

/// Both bookmarks made once for one access to a place (`027` T061, contract C4):
/// - `forReader`: plain bookmark handed to `FileReaderService.xpc`
/// - `saved`: security-scoped bookmark kept for restoring or favorites
public final class PlaceAccess: Sendable {
    public let forReader: Data
    public let saved: Data?

    public init(forReader: Data, saved: Data?) {
        self.forReader = forReader
        self.saved = saved
    }

    /// Creates both bookmarks on a dedicated thread (never the main actor), before the first question to the reader.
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
            let thread = Thread {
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
            thread.name = "PlaceAccess bookmark"
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }
}
