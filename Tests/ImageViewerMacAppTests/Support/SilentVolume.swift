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
        var now: Date = Date(timeIntervalSinceReferenceDate: 1_000_000)
        var releasedCopies: [UInt64] = []
        var endedAccesses: [UInt64] = []
        var nextCopyID: UInt64 = 1
    }

    private let condition = NSCondition()
    private let state: Mutex<State>

    /// The names of the items that are silent. "*" stands for all.
    init(_ silent: Set<String> = []) { state = Mutex(State(silent: silent)) }

    var now: Date { state.withLock { $0.now } }
    func advance(by seconds: TimeInterval) { state.withLock { $0.now = $0.now.addingTimeInterval(seconds) } }
    var releasedCopies: [UInt64] { state.withLock { $0.releasedCopies } }
    var endedAccesses: [UInt64] { state.withLock { $0.endedAccesses } }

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
        var access = LocationAccess.direct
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
        access.plainBookmark = { [self] url in
            look(at: url.lastPathComponent)
            return try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        access.canonicalize = { [self] url in
            look(at: url.lastPathComponent)
            return ContainerLocation.canonicalize(url)
        }
        access.itemKind = { [self] bookmark, targetPath, completion in
            look(at: URL(fileURLWithPath: targetPath, isDirectory: false).lastPathComponent)
            LocationAccess.direct.itemKind(bookmark, targetPath, completion)
        }
        access.listFolder = { [self] bookmark, targetPath, recursive, sortMode, completion in
            look(at: URL(fileURLWithPath: targetPath, isDirectory: true).lastPathComponent)
            LocationAccess.direct.listFolder(bookmark, targetPath, recursive, sortMode, completion)
        }
        access.openFile = { [self] bookmark, targetPath, completion in
            look(at: URL(fileURLWithPath: targetPath, isDirectory: false).lastPathComponent)
            LocationAccess.direct.openFile(bookmark, targetPath) { result in
                switch result {
                case .success(let opened):
                    let copyID = self.state.withLock { s -> UInt64 in
                        let id = s.nextCopyID
                        s.nextCopyID += 1
                        return id
                    }
                    completion(.success((opened.handle, opened.snapshot, copyID)))
                case .failure(let error):
                    completion(.failure(error))
                }
            }
        }
        access.releaseFileCopy = { [self] copyID in
            state.withLock { $0.releasedCopies.append(copyID) }
        }
        access.fileState = { [self] bookmark, targetPath, completion in
            look(at: URL(fileURLWithPath: targetPath, isDirectory: false).lastPathComponent)
            LocationAccess.direct.fileState(bookmark, targetPath, completion)
        }
        access.readLeadingBytes = { [self] bookmark, targetPath, maxBytes, completion in
            look(at: URL(fileURLWithPath: targetPath, isDirectory: false).lastPathComponent)
            LocationAccess.direct.readLeadingBytes(bookmark, targetPath, maxBytes, completion)
        }
        access.folderSize = { [self] bookmark, targetPath, completion in
            look(at: URL(fileURLWithPath: targetPath, isDirectory: true).lastPathComponent)
            LocationAccess.direct.folderSize(bookmark, targetPath, completion)
        }
        access.endAccess = { [self] accessID in
            state.withLock { $0.endedAccesses.append(accessID) }
        }
        return access
    }
}
