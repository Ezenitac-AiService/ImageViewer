import AppKit
import ImageViewerCore
import SwiftUI

/// Browser card context menu (`018` US4, T056, contract C7/C8). It acts on the selection when the
/// card belongs to it, else on the card alone. Inside an archive only Show Info and Reveal stay
/// enabled. There is no permanent-delete item (FR-018).
struct BrowserCardContextMenu: View {
    @ObservedObject var model: MacViewerModel
    let item: BrowserItem

    private var targets: [BrowserItem] {
        model.browserSelection.contains(item.id) ? model.selectedBrowserItems : [item]
    }

    private func select() -> [BrowserItem] { model.actionTargets(for: item) }

    var body: some View {
        let targets = self.targets
        let busyElsewhere = model.fileCommandBlockedReason
        let blocked = model.isBrowserInputBlocked || busyElsewhere != nil
        let mutable = model.isSelectionMutable && !blocked
        let validation = model.groupValidation(for: targets)

        Button(model.localized("tab.openInNewTab")) { model.openInNewTab(targets) }
            .disabled(!model.canOpenInNewTab(targets))
        Divider()
        Button(model.localized("selection.menu.showInfo")) {
            let items = select()
            model.showInfo(for: items, anchorID: item.id)
        }
        Divider()
        if let busyElsewhere { Text(busyElsewhere) }
        Button(model.localized("selection.menu.newFolder")) {
            model.requestNewFolderFromSelection(select())
        }
        .disabled(blocked || validation != .ok)
        if case .disabled(let reason) = validation, reason != .empty {
            Text(model.groupDisabledReasonText(reason))
        }
        Divider()
        Button(model.localized("selection.menu.trash")) {
            let items = select()
            Task { await model.requestBatchTrash(items) }
        }
        .disabled(!mutable)
        Button(model.localized("selection.menu.copyTo")) {
            let items = select()
            Task { await model.copyItems(items) }
        }
        .disabled(!mutable)
        Button(model.localized("selection.menu.moveTo")) {
            let items = select()
            Task { await model.moveItems(items) }
        }
        .disabled(!mutable)
        Menu(model.localized("selection.menu.tags")) {
            ForEach(FinderColorTag.allCases, id: \.self) { color in
                Button(model.localized("tag.\(color.rawValue)")) {
                    model.toggleColorTag(color, forItems: select())
                }
                // A context menu ignores `disabled` on the submenu itself.
                .disabled(!mutable)
            }
        }
        .disabled(!mutable)
        Divider()
        Button(model.localized(model.isArchiveSession ? "selection.menu.revealArchive" : "selection.menu.reveal")) {
            model.revealItems(select())
        }
    }
}
