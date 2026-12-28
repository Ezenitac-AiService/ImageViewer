import Foundation
import ImageViewerCore
import Synchronization

private func runAccessStopOffMain(
    _ url: URL,
    stop: @escaping @Sendable (URL) -> Void,
    onEnd: (@Sendable () -> Void)?
) {
    if !Thread.isMainThread {
        onEnd?()
        stop(url)
        return
    }
    let thread = Thread {
        onEnd?()
        stop(url)
    }
    thread.name = "FolderAccessGrant stop"
    thread.qualityOfService = .utility
    thread.start()
}

/// Sandbox access to one folder or file, shared by every window, tab, and Undo step that needs it
/// (`019` R6). Access ends when the last holder lets go: `NSURL` starts and stops must be balanced,
/// and the app loses access at the last stop.
public final class FolderAccessGrant: Sendable {
    public let url: URL
    private let stop: @Sendable (URL) -> Void
    private let storedPlaceAccess: Mutex<PlaceAccess?>
    private let onEnd: (@Sendable () -> Void)?

    fileprivate init(
        url: URL,
        placeAccess: PlaceAccess? = nil,
        stop: @escaping @Sendable (URL) -> Void,
        onEnd: (@Sendable () -> Void)? = nil
    ) {
        self.url = url
        self.storedPlaceAccess = Mutex(placeAccess)
        self.stop = stop
        self.onEnd = onEnd
    }

    public var placeAccess: PlaceAccess? {
        storedPlaceAccess.withLock { $0 }
    }

    public func setPlaceAccess(_ placeAccess: PlaceAccess?) {
        storedPlaceAccess.withLock { $0 = placeAccess }
    }

    deinit {
        storedPlaceAccess.withLock { $0 = nil }
        runAccessStopOffMain(url, stop: stop, onEnd: onEnd)
    }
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
        grant(for: url, placeAccess: nil, onEnd: nil)
    }

    /// The grant for `url` carrying `placeAccess`, or `nil` when the URL carries no security scope.
    public func grant(
        for url: URL,
        placeAccess: PlaceAccess?,
        onEnd: (@Sendable () -> Void)? = nil
    ) -> FolderAccessGrant? {
        let key = ContainerLocation.normalizeCanonicalPath(url.path)
        if let existing = grants[key]?.value {
            if let placeAccess, existing.placeAccess == nil {
                existing.setPlaceAccess(placeAccess)
            }
            return existing
        }
        grants = grants.filter { $0.value.value != nil }
        guard start(url) else { return nil }
        let grant = FolderAccessGrant(url: url, placeAccess: placeAccess, stop: stop, onEnd: onEnd)
        grants[key] = WeakGrant(value: grant)
        return grant
    }

    /// Starts security-scope access off the main actor while keeping starts and ends strictly balanced (`027` T017).
    public func grantAsync(
        for url: URL,
        placeAccess: PlaceAccess? = nil,
        onEnd: (@Sendable () -> Void)? = nil
    ) async -> FolderAccessGrant? {
        let key = ContainerLocation.normalizeCanonicalPath(url.path)
        if let existing = grants[key]?.value {
            if let placeAccess, existing.placeAccess == nil {
                existing.setPlaceAccess(placeAccess)
            }
            return existing
        }
        grants = grants.filter { $0.value.value != nil }
        let start = self.start
        let started: Bool = await withCheckedContinuation { continuation in
            let thread = Thread {
                continuation.resume(returning: start(url))
            }
            thread.name = "FolderAccessGrant start"
            thread.qualityOfService = .userInitiated
            thread.start()
        }
        guard started else { return nil }
        if let existing = grants[key]?.value {
            // Another concurrent request registered a grant while we were starting; balance this extra start.
            runAccessStopOffMain(url, stop: stop, onEnd: nil)
            if let placeAccess, existing.placeAccess == nil {
                existing.setPlaceAccess(placeAccess)
            }
            return existing
        }
        let grant = FolderAccessGrant(url: url, placeAccess: placeAccess, stop: stop, onEnd: onEnd)
        grants[key] = WeakGrant(value: grant)
        return grant
    }
}
