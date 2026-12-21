import Foundation

/// Path canonicalization, root-boundary delimiter checking, and symlink rejection (CWE-22).
public enum PathGuard {
    public static func rejectSymlink(at url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey])
        if values.isSymbolicLink == true {
            throw ViewerError.symlinkRejected
        }
    }

    public static func validateContainedRegularFile(_ fileURL: URL, inside rootURL: URL) throws -> URL {
        // Reject symbolic link before resolving so link escapes cannot be masked.
        if (try? fileURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
            throw ViewerError.symlinkRejected
        }
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else {
            throw ViewerError.pathEscapeRejected
        }
        let attrs = try fm.attributesOfItem(atPath: fileURL.path)
        if let fileType = attrs[.type] as? FileAttributeType {
            if fileType == .typeSymbolicLink {
                throw ViewerError.symlinkRejected
            }
            if fileType != .typeRegular {
                throw ViewerError.pathEscapeRejected
            }
        }

        let canonicalRoot = rootURL.resolvingSymlinksInPath().standardizedFileURL.path
        let canonicalFile = fileURL.resolvingSymlinksInPath().standardizedFileURL.path
        let rootPrefix = canonicalRoot.hasSuffix("/") ? canonicalRoot : canonicalRoot + "/"
        guard canonicalFile.hasPrefix(rootPrefix) else {
            throw ViewerError.pathEscapeRejected
        }
        return URL(fileURLWithPath: canonicalFile)
    }
}
