import Foundation
import Synchronization
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// Locations that do not answer until `answer()`, and volumes that are not connected, at the boundary to the system
/// (`019` T114). Everything else is looked up on the real disk.
final class SilentVolume: Sendable {
    private struct State {
        var silent: Set<String>
        var unplugged: Set<String> = []
        var looks: [String: Int] = [:]
        var connecting: [Bool] = []
    }

    private let condition = NSCondition()
    private let state: Mutex<State>

    /// The names of the items that are silent. "*" stands for all.
    init(_ silent: Set<String> = []) { state = Mutex(State(silent: silent)) }

    func looks(at name: String) -> Int { state.withLock { $0.looks[name] ?? 0 } }
    /// Whether each bookmark so far was allowed to connect its volume.
    var connecting: [Bool] { state.withLock { $0.connecting } }
    func unplug(_ names: Set<String>) { state.withLock { $0.unplugged = names } }
    func silence(_ names: Set<String>) { state.withLock { $0.silent = names } }

    func answer() {
        state.withLock { $0.silent = [] }
        condition.withLock { condition.broadcast() }
    }

    private func look(at name: String) {
        state.withLock { $0.looks[name, default: 0] += 1 }
        condition.withLock {
            while state.withLock({ !$0.silent.isDisjoint(with: [name, "*"]) }) { condition.wait() }
        }
    }

    var access: LocationAccess {
        var access = LocationAccess()
        access.folder = { [self] bookmark, connects in
            state.withLock { $0.connecting.append(connects) }
            let name = MacBookmarkStore.expectedURL(of: bookmark)?.lastPathComponent ?? ""
            if state.withLock({ $0.unplugged.contains(name) }), !connects { return .notConnected }
            return MacBookmarkStore().folder(of: bookmark, connectsVolume: connects)
        }
        access.item = { [self] tab, root in
            let url = SavedWindowList.expectedURL(tab, root: root) ?? root
            look(at: url.lastPathComponent)
            return SavedWindowList.resolve(tab, root: root)
        }
        access.state = { [self] url, kind in
            look(at: url.lastPathComponent)
            return .of(url, isFolder: kind == .folder)
        }
        access.bookmark = { [self] url in
            look(at: url.lastPathComponent)
            return try MacBookmarkStore().createBookmark(for: url)
        }
        access.canonicalize = { [self] url in
            look(at: url.lastPathComponent)
            return ContainerLocation.canonicalize(url)
        }
        return access
    }
}
