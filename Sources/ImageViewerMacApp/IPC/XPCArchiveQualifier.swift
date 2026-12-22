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
        } catch let error as ViewerError {
            switch error {
            case .helperCrashed, .helperTimedOut, .helperUnavailable:
                return .transientFailure
            default:
                // The helper reports empty and corrupt archives alike; neither qualifies (Q8).
                return .corrupt
            }
        } catch {
            return .corrupt
        }
    }
}
