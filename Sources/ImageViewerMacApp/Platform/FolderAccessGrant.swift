import Foundation

/// Sandbox access to one folder or file, shared by every window, tab, and Undo step that needs it
/// (`019` R6). Access ends when the last holder lets go: `NSURL` starts and stops must be balanced,
/// and the app loses access at the last stop.
public final class FolderAccessGrant: Sendable {
    public let url: URL
    private let stop: @Sendable (URL) -> Void

    fileprivate init(url: URL, stop: @escaping @Sendable (URL) -> Void) {
        self.url = url
        self.stop = stop
    }

    deinit { stop(url) }
}

@MainActor
public final class FolderAccessRegistry {
    private let start: @Sendable (URL) -> Bool
    private let stop: @Sendable (URL) -> Void
    // Not an `NSMapTable`: it hands out autoreleased references, which would delay the last stop.
    private struct WeakGrant { weak var value: FolderAccessGrant? }
    private var grants: [String: WeakGrant] = [:]

    public init(
        start: @escaping @Sendable (URL) -> Bool = { $0.startAccessingSecurityScopedResource() },
        stop: @escaping @Sendable (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }
    ) {
        self.start = start
        self.stop = stop
    }

    /// The grant for `url`, or `nil` when the URL carries no security scope.
    public func grant(for url: URL) -> FolderAccessGrant? {
        let key = url.standardizedFileURL.path
        if let existing = grants[key]?.value { return existing }
        grants = grants.filter { $0.value.value != nil }
        guard start(url) else { return nil }
        let grant = FolderAccessGrant(url: url, stop: stop)
        grants[key] = WeakGrant(value: grant)
        return grant
    }
}
