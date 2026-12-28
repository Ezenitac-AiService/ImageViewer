import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `018` Phase 8 (T069–T076, T079): whole-selection batches, re-entrancy, Show Info, notices.
@Suite("018 Convergence flow (T069–T076, T079)", .serialized)
@MainActor
struct SelectionConvergenceTests {
    private func select(_ model: MacViewerModel, _ names: [String]) -> [BrowserItem] {
        model.browserSelection.clear()
        for item in model.browserItems where names.contains(item.name) { model.browserSelection.toggle(item.id) }
        return model.selectedBrowserItems
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private let mixed = ["nested", "book.cbz", "img001.png", "img002.png"]

    // MARK: T069

    @Test("Batch Trash covers folders and archives; one ⌘Z restores the whole selection")
    func mixedTrash() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let trash = FolderTrashOperator(trash: tree.trash)
        let model = await SelectionTestModel.make(tree: tree, trash: trash)
        let before = model.browserItems.map(\.id)
        await model.requestBatchTrash(select(model, mixed))
        #expect(model.batchTrashConfirmation?.count == 4)
        await model.confirmBatchTrash()
        #expect(Set(trash.trashedNames) == Set(mixed))
        #expect(!exists(tree.nested))
        #expect(!exists(tree.cbz))
        #expect(Set(model.browserItems.map(\.name)).isDisjoint(with: mixed))
        #expect(model.browserSelection.isEmpty)
        await model.undoAndWait()
        #expect(exists(tree.nested.appendingPathComponent("deep/b.bin")))
        #expect(exists(tree.cbz))
        for url in tree.images { #expect(exists(url)) }
        #expect(model.browserItems.map(\.id) == before)
        #expect(model.lastUndoableAction == nil)
        #expect(model.fileActionMessage == nil)
    }

    @Test("A single folder follows confirmBeforeTrash and can be undone")
    func singleFolderTrash() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash))
        model.updateGallerySettings { $0.confirmBeforeTrash = false }
        await model.requestBatchTrash(select(model, ["nested"]))
        #expect(model.batchTrashConfirmation == nil)
        #expect(!exists(tree.nested))
        await model.undoAndWait()
        #expect(exists(tree.nested))
        #expect(model.browserItems.contains { $0.name == "nested" })
    }

    @Test("Batch Move and Copy cover folders and archives")
    func mixedMoveAndCopy() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let destination = try GalleryFixtureBuilder.makeFolder("dest", in: tree.root)
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash))
        await model.moveItems(select(model, mixed), to: destination)
        for name in mixed { #expect(exists(destination.appendingPathComponent(name)), "\(name)") }
        #expect(!exists(tree.nested))
        await model.undoAndWait()
        for name in mixed { #expect(exists(tree.folder.appendingPathComponent(name)), "\(name)") }
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)

        await model.copyItems(select(model, mixed), to: destination)
        #expect(exists(destination.appendingPathComponent("nested/deep/b.bin")))
        #expect(exists(destination.appendingPathComponent("book.cbz")))
        #expect(exists(tree.nested))
        #expect(model.lastUndoableAction == nil)
    }

    @Test("Moving or copying a folder into itself is refused and changes nothing")
    func folderIntoItself() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash))
        let inside = tree.nested.appendingPathComponent("deep")
        let before = try FileManager.default.subpathsOfDirectory(atPath: tree.folder.path).sorted()
        await model.moveItems(select(model, ["img001.png", "nested"]), to: inside)
        #expect(model.diagnosticMessage?.contains("nested") == true)
        #expect(try FileManager.default.subpathsOfDirectory(atPath: tree.folder.path).sorted() == before)
        await model.copyItems(select(model, ["nested"]), to: inside)
        #expect(model.diagnosticMessage?.contains("nested") == true)
        #expect(try FileManager.default.subpathsOfDirectory(atPath: tree.folder.path).sorted() == before)
        #expect(model.lastUndoableAction == nil)
    }

    @Test("Color tags reach folders and archives, and a partly tagged selection becomes fully tagged")
    func mixedTags() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash))
        await model.tagAndWait(.green, select(model, ["img001.png"]))
        await model.tagAndWait(.green, select(model, mixed))
        for item in model.browserItems where mixed.contains(item.name) { #expect(item.tags.contains(.green), "\(item.name)") }
        #expect(FinderColorTag.canonicalSet(from: try SystemFinderTagOperator().readTagNames(at: tree.nested)) == [.green])
        await model.tagAndWait(.green, select(model, mixed))
        for item in model.browserItems where mixed.contains(item.name) { #expect(!item.tags.contains(.green), "\(item.name)") }
    }

    // MARK: T071

    @Test("While a batch runs, cards do not open, containers do not change, and no second batch starts")
    func reentrancy() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let destination = try GalleryFixtureBuilder.makeFolder("dest", in: tree.root)
        let organizer = BlockingOrganizer()
        let trash = FolderTrashOperator(trash: tree.trash)
        let model = await SelectionTestModel.make(tree: tree, organizer: organizer, trash: trash)
        let items = select(model, ["img001.png"])
        let folderItem = try #require(model.browserItems.first { $0.name == "nested" })
        let batch = Task { await model.copyItems(items, to: destination) }
        #expect(await waitUntil { model.batchRunner.isRunning })
        await model.browserClick(folderItem, command: false, shift: false)
        await model.browserClick(folderItem, command: true, shift: false)
        #expect(model.browserSelection.ids == items.map(\.id))
        await model.openFolderAndWait(url: tree.nested, persistBookmark: false)
        #expect(model.currentFolderURL?.lastPathComponent == "work")
        #expect(model.viewMode == .browser)
        model.requestNewFolderFromSelection(items)
        #expect(model.newFolderPrompt == nil)
        model.requestMoveToTrash()
        #expect(model.trashConfirmation == nil)
        await model.requestBatchTrash(items)
        #expect(model.batchTrashConfirmation == nil)
        organizer.release.signal()
        await batch.value
        #expect(exists(destination.appendingPathComponent("img001.png")))
        #expect(trash.trashedNames.isEmpty)
        await model.browserClick(folderItem, command: true, shift: false)
        #expect(model.browserSelection.contains(folderItem.id))
    }

    @Test("A card still opens while the filter field has focus")
    func clickWithFilterFocus() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash))
        model.isTextInputFocused = true
        let image = try #require(model.browserItems.first { $0.name == "img002.png" })
        await model.browserClick(image, command: false, shift: false)
        #expect(model.viewMode == .singleImage)
        #expect(model.session.currentEntry?.id == image.id)
    }

    // MARK: T075

    @Test("Reveal selects the whole selection with one Finder call")
    func revealAll() async throws {
        let tree = try SelectionFixtureBuilder.build(imageCount: 25)
        defer { tree.cleanUp() }
        let recorder = RevealRecorder()
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash), clipboard: recorder)
        #expect(model.selectAllBrowserItems())
        let items = model.selectedBrowserItems
        model.revealItems(items)
        #expect(recorder.reveals == [items.map(\.url)])
        #expect(items.count > 25)
    }

    // MARK: T072–T074

    private func metadata(camera: CameraMetadata?) -> DecodedFrameMetadata {
        DecodedFrameMetadata(
            generationID: 0, format: .jpeg, pixelWidth: 8, pixelHeight: 6, frameCount: 1, fileSizeBytes: 10,
            exifOrientation: .up, frameDurationSeconds: 0.1,
            colorSpace: ColorSpacePayload(canonicalName: nil, iccProfileData: nil),
            declaredPixelFormat: .bgra8, camera: camera
        )
    }

    @Test("Show Info lists the available EXIF camera fields and omits missing ones")
    func cameraFields() async throws {
        let tree = try SelectionFixtureBuilder.build(imageCount: 2)
        defer { tree.cleanUp() }
        let camera = CameraMetadata(make: "Acme", model: "Model 1", lens: nil, exposureSeconds: 0.004, aperture: 2.8, iso: 400)
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash), metadata: metadata(camera: camera))
        model.showInfo(for: select(model, ["img001.png"]))
        #expect(await waitUntil { model.selectionInfo?.single != nil })
        #expect(model.selectionInfo?.singleCamera == camera)
        let rows = SelectionInfoPopover.cameraRows(camera)
        #expect(rows.map(\.key) == ["info.selection.camera", "info.selection.exposure", "info.selection.aperture", "info.selection.iso"])
        #expect(rows.map(\.value) == ["Acme Model 1", "1/250 s", "f/2.8", "400"])
        // Two images: no single-image details.
        model.showInfo(for: select(model, ["img001.png", "img002.png"]))
        #expect(model.selectionInfo?.singleCamera == nil)
    }

    @Test("The capture time shows the camera's clock, whatever the local time zone")
    func captureTime() throws {
        let date = try #require(ExifCaptureDate.parse("2026:05:01 10:07:00"))
        let text = SelectionInfoPopover.captureText(date, locale: Locale(identifier: "en_GB"))
        #expect(text.contains("10:07"), "\(text)")
    }

    @Test("An unreadable subfolder keeps the sum and marks it partial")
    func partialFolderSize() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let secret = try GalleryFixtureBuilder.makeFolder("secret", in: tree.nested)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: secret.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: secret.path) }
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash))
        model.showInfo(for: select(model, ["nested"]))
        #expect(await waitUntil { model.selectionInfo?.isCalculating == false })
        #expect(model.selectionInfo?.totalBytes == tree.nestedBytes)
        #expect(model.selectionInfo?.isFolderSizePartial == true)
    }

    @Test("Every selection change closes Show Info and cancels its task")
    func selectionChangeClosesInfo() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash))
        let other = try #require(model.browserItems.first { $0.name == "img003.png" })
        let changes: [@MainActor () async -> Void] = [
            { await model.browserClick(other, command: true, shift: false) },
            { await model.browserClick(other, command: false, shift: true) },
            { model.selectAllBrowserItems() },
            { model.filterText = "img" },
            { model.setBrowserSort(key: .name, ascending: false) },
        ]
        for (index, change) in changes.enumerated() {
            model.showInfo(for: select(model, ["nested"]))
            let task = try #require(model.selectionInfoTask)
            #expect(model.selectionInfo != nil)
            await change()
            #expect(model.selectionInfo == nil, "change \(index)")
            #expect(task.isCancelled, "change \(index)")
            model.filterText = ""
        }
    }

    // MARK: T076, T079

    @Test("An out-of-range locked zoom in the settings file clamps with one notice")
    func lockedZoomClampNotice() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let file = tree.root.appendingPathComponent("settings.json")
        var saved = AppSettings.default
        saved.zoomLockEnabled = true
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any])
        object["lockedZoomScale"] = 99.0
        try JSONSerialization.data(withJSONObject: object).write(to: file)
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash))
        #expect(model.session.zoomScale == ViewTransform.maxZoom)
        #expect(model.gallery.notice?.text == model.localized("lock.zoomClamped"))
        model.gallery.clearNotice()
        model.nextImage()
        #expect(model.gallery.notice == nil)
    }

    @Test("Wheel zoom refreshes the Info HUD percentage")
    func wheelZoomRefreshesInfo() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash))
        let entry = try #require(model.session.currentEntry)
        model.currentInfo = ImageInfoSnapshot(url: entry.url, metadata: metadata(camera: nil).imageMetadata, zoomScale: model.session.zoomScale)
        let before = try #require(model.currentInfo?.zoomPercent)
        model.zoomAnchored(scale: model.session.zoomScale * 2, pan: .zero)
        #expect(model.currentInfo?.zoomPercent == before * 2)
    }
}
