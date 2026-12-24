import Foundation
import Testing
@testable import ImageViewerCore

/// `019` T099 (data-model §1 `FileWatch`): a file is followed through changes and never mistaken for
/// another item with the same location.
@Suite("019 FileWatch (T099)")
struct FileWatchTests {
    private let first = OperationID(), second = OperationID()

    private func change(removed: Set<String> = [], renamed: [String: String] = [:], added: Set<String> = [],
                        operation: OperationID = OperationID(), undoes: OperationID? = nil) -> FolderChange {
        FolderChange(removed: removed, renamed: renamed, added: added, origin: UUID(), operation: operation, undoes: undoes)
    }

    private func watch(_ path: String = "/r/A/a.png", after changes: FolderChange...) -> FileWatch {
        var watch = FileWatch(path: path)
        for change in changes { watch.apply(change) }
        return watch
    }

    @Test("Removing or renaming the item, or a folder above it, makes it gone")
    func goes() {
        #expect(watch().state == .present)
        #expect(watch(after: change(removed: ["/r/A/a.png"], operation: first)).state == .gone(by: first))
        #expect(watch(after: change(removed: ["/r"], operation: first)).state == .gone(by: first))
        #expect(watch(after: change(renamed: ["/r/A/a.png": "/r/A/b.png"], operation: first)).state == .gone(by: first))
        #expect(watch(after: change(renamed: ["/r/A": "/r/B"], operation: first)).state == .gone(by: first))
    }

    @Test("Changes of other items do not matter")
    func others() {
        #expect(watch(after: change(removed: ["/r/A/b.png", "/r/A/a", "/r/B"]), change(renamed: ["/r/A/b.png": "/r/A/c.png"]),
                      change(added: ["/r/A/a.png"])).isPresent)
    }

    @Test("Only Undo of the same operation brings it back")
    func returns() {
        let trashed = change(removed: ["/r/A/a.png"], operation: first)
        #expect(watch(after: trashed, change(added: ["/r/A/a.png"], undoes: first)).isPresent)
        #expect(watch(after: trashed, change(added: ["/r/A/a.png"])).state == .gone(by: first))
        #expect(watch(after: trashed, change(added: ["/r/A/a.png"], undoes: second)).state == .gone(by: first))
        #expect(watch(after: trashed, change(renamed: ["/r/A/b.png": "/r/A/a.png"], undoes: second)).state == .gone(by: first))
        let renamed = change(renamed: ["/r/A/a.png": "/r/A/b.png"], operation: first)
        #expect(watch(after: renamed, change(renamed: ["/r/A/b.png": "/r/A/a.png"], undoes: first)).isPresent)
        #expect(watch(after: renamed, change(renamed: ["/r/A/c.png": "/r/A/a.png"])).state == .gone(by: first))
    }

    @Test("It returns with the folder above it")
    func returnsWithFolder() {
        #expect(watch(after: change(removed: ["/r/A"], operation: first), change(added: ["/r/A"], undoes: first)).isPresent)
        #expect(watch(after: change(removed: ["/r/A"], operation: first), change(added: ["/r/A"])).state == .gone(by: first))
    }

    @Test("An item that Undo could not put back stays gone")
    func partialUndo() {
        let state = watch(after: change(removed: ["/r/A/a.png", "/r/A/b.png"], operation: first),
                          change(added: ["/r/A/b.png"], undoes: first)).state
        #expect(state == .gone(by: first))
    }

    @Test("While it is gone, other changes of its location do not matter")
    func staysWithFirstOperation() {
        let state = watch(after: change(removed: ["/r/A/a.png"], operation: first), change(renamed: ["/r/A/b.png": "/r/A/a.png"]),
                          change(removed: ["/r/A/a.png"], operation: second)).state
        #expect(state == .gone(by: first))
    }

    @Test("Following many files at once gives the same result as one by one")
    func many() {
        let paths = ["/r/A/a.png", "/r/A/b.png", "/r/A/sub/a.png", "/r/B/a.png", "/a.png"]
        let changes = [change(removed: ["/r/A/sub", "/r/A/a.png"], renamed: ["/r/B/a.png": "/r/B/x.png"], operation: first),
                       change(removed: ["/a.png"], operation: second),
                       change(renamed: ["/r/B/x.png": "/r/B/a.png"], added: ["/r/A/sub"], undoes: first)]
        var together = paths.map(FileWatch.init(path:))
        var single = together
        for change in changes {
            FileWatch.apply(change, to: &together)
            for index in single.indices { single[index].apply(change) }
        }
        #expect(together == single)
        #expect(together.map(\.isPresent) == [false, true, true, true, false])
    }
}
