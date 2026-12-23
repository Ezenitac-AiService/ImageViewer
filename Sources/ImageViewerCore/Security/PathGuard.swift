import Foundation

/// Path canonicalization, root-boundary delimiter checking, and symlink rejection (CWE-22).
public enum PathGuard {
    public static func rejectSymlink(at url: URL) throws {
        let values = try fresh(url).resourceValues(forKeys: [.isSymbolicLinkKey])
        if values.isSymbolicLink == true {
            throw ViewerError.symlinkRejected
        }
    }

    /// A `URL` from a folder listing keeps the values read then. Security checks must see the file as
    /// it is now, so a listed file replaced by a symlink is still rejected (`018` T097).
    private static func fresh(_ url: URL) -> URL {
        var copy = url
        copy.removeAllCachedResourceValues()
        return copy
    }

    /// Like `validateContainedRegularFile`, but also accepts a folder (`018` batch actions).
    /// `itemURL` must exist strictly inside `rootURL` and must not be a symbolic link.
    public static func validateContainedItem(_ itemURL: URL, inside rootURL: URL) throws {
        try rejectSymlink(at: itemURL)
        let root = rootURL.resolvingSymlinksInPath().standardizedFileURL.path
        let item = itemURL.resolvingSymlinksInPath().standardizedFileURL.path
        guard FileManager.default.fileExists(atPath: item),
              item.hasPrefix(root.hasSuffix("/") ? root : root + "/") else {
            throw ViewerError.pathEscapeRejected
        }
    }

    public static func validateContainedRegularFile(_ fileURL: URL, inside rootURL: URL) throws -> URL {
        // Reject symbolic link before resolving so link escapes cannot be masked.
        if (try? fresh(fileURL).resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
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
