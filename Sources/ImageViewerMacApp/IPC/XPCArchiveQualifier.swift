import Foundation
import ImageViewerCore

/// Production `ArchiveQualifying` (contract C3): the central directory is read only inside
/// `DecoderService.xpc` through `IsolatedDecoderClient.indexArchive`. No in-process fallback.
public struct XPCArchiveQualifier: ArchiveQualifying {
    public let client: IsolatedDecoderClient

    public init(client: IsolatedDecoderClient) {
        self.client = client
    }

    public func qualify(archiveURL: URL) async -> ArchiveQualification {
        do {
            let index = try await client.indexArchive(
                url: archiveURL,
                generationID: 0,
                maxEntries: ZipArchiveReader.maxAllowedEntries
            )
            if index.entries.isEmpty { return .empty }
            return index.hasEncryptedEntries ? .encrypted : .hasImages
        } catch {
            return archiveErrorMessageKey(for: error) == "error.placeUnread" ? .transientFailure : .corrupt
        }
    }
}
