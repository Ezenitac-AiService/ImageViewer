import AppKit
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `028` T015 / FR-008a / contract C3: bounded `2 s` wait and explicit user decision when quitting
/// (`⌘Q`) or closing a window (`⌘W`) while a batch or single-item file command is active.
@Suite("028 Quit and close bounded wait (T015)", .serialized)
@MainActor
struct QuitFileCommandTests {
    @Test("Default quitWait is 2 seconds for both app delegate and window controller")
    func defaultQuitWaitIsTwoSeconds() throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.coordinator.open([f.files.a])
        let controller = f.coordinator.controllers.first
        #expect(f.delegate.quitWait == .seconds(2))
        if let controller {
            #expect(controller.quitWait == .seconds(2))
        }
    }

    @Test("Quit finishes cleanly without prompting when batch command ends within quitWait")
    func quitBatchFinishesCleanly() async throws {
        let organizer = BlockingOrganizer()
        let f = try WindowFixture(organizer: organizer)
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.files.root)
        f.coordinator.open([f.files.a])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 1 })
        #expect(await f.shown())

        let model = f.coordinator.controllers[0].model
        var replies: [Bool] = []
        var promptCalls = 0
        f.delegate.quitWait = .milliseconds(500)
        f.delegate.replyToTerminate = { replies.append($0) }
        f.delegate.quitPrompt = { _, _, _ in
            promptCalls += 1
            return .quitAnyway
        }

        let items = model.browserItems.filter { $0.entry != nil }
        let batch = Task { await model.copyItems(items, to: dest) }
        #expect(await waitUntil { organizer.hasStarted })

        #expect(f.delegate.applicationShouldTerminate(NSApplication.shared) == .terminateLater)
        organizer.release.signal()
        #expect(await waitUntil { replies == [true] })
        await batch.value

        #expect(promptCalls == 0)
        #expect(f.delegate.lastQuitDecision == .finishedCleanly)
    }

    @Test("Quit prompts after quitWait on stalled batch command; keepWaiting cancels termination")
    func quitBatchKeepWaitingCancelsTermination() async throws {
        let organizer = BlockingOrganizer()
        let f = try WindowFixture(organizer: organizer)
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.files.root)
        f.coordinator.open([f.files.a])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 1 })
        #expect(await f.shown())

        let model = f.coordinator.controllers[0].model
        var replies: [Bool] = []
        var capturedKinds: [QuitPromptKind] = []
        f.delegate.quitWait = .milliseconds(80)
        f.delegate.replyToTerminate = { replies.append($0) }
        f.delegate.quitPrompt = { kind, _, _ in
            capturedKinds.append(kind)
            return .keepWaiting
        }

        let items = model.browserItems.filter { $0.entry != nil }
        let batch = Task { await model.copyItems(items, to: dest) }
        #expect(await waitUntil { organizer.hasStarted })

        #expect(f.delegate.applicationShouldTerminate(NSApplication.shared) == .terminateLater)
        #expect(await waitUntil { replies == [false] })
        #expect(capturedKinds == [.quit])
        #expect(f.delegate.lastQuitDecision == .keepWaiting)

        organizer.release.signal()
        await batch.value
    }

    @Test("Quit prompts after quitWait on stalled batch command; quitAnyway allows termination")
    func quitBatchQuitAnywayAllowsTermination() async throws {
        let organizer = BlockingOrganizer()
        let f = try WindowFixture(organizer: organizer)
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.files.root)
        f.coordinator.open([f.files.a])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 1 })
        #expect(await f.shown())

        let model = f.coordinator.controllers[0].model
        var replies: [Bool] = []
        var capturedKinds: [QuitPromptKind] = []
        f.delegate.quitWait = .milliseconds(80)
        f.delegate.replyToTerminate = { replies.append($0) }
        f.delegate.quitPrompt = { kind, _, _ in
            capturedKinds.append(kind)
            return .quitAnyway
        }

        let items = model.browserItems.filter { $0.entry != nil }
        let batch = Task { await model.copyItems(items, to: dest) }
        #expect(await waitUntil { organizer.hasStarted })

        #expect(f.delegate.applicationShouldTerminate(NSApplication.shared) == .terminateLater)
        #expect(await waitUntil { replies == [true] })
        #expect(capturedKinds == [.quit])
        #expect(f.delegate.lastQuitDecision == .quitAnyway)

        // Release blocked organizer so test cleanup completes cleanly.
        organizer.release.signal()
        await batch.value
    }

    @Test("Single-item active command triggers quitWait and prompt on applicationShouldTerminate")
    func quitSingleItemCommandTriggersWaitAndDecision() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.coordinator.open([f.files.a])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 1 })
        #expect(await f.shown())

        let model = f.coordinator.controllers[0].model
        let gate = AsyncSemaphore()
        model.launchSingleCommand { await gate.wait() }
        #expect(model.hasActiveFileCommand)
        #expect(!model.batchRunner.isRunning)

        var replies: [Bool] = []
        var capturedKinds: [QuitPromptKind] = []
        f.delegate.quitWait = .milliseconds(80)
        f.delegate.replyToTerminate = { replies.append($0) }
        f.delegate.quitPrompt = { kind, _, _ in
            capturedKinds.append(kind)
            return .keepWaiting
        }

        #expect(f.delegate.applicationShouldTerminate(NSApplication.shared) == .terminateLater)
        #expect(await waitUntil { replies == [false] })
        #expect(capturedKinds == [.quit])
        #expect(f.delegate.lastQuitDecision == .keepWaiting)

        // Second attempt where the user chooses quitAnyway allows termination without waiting for the gate.
        f.delegate.quitPrompt = { kind, _, _ in
            capturedKinds.append(kind)
            return .quitAnyway
        }
        #expect(f.delegate.applicationShouldTerminate(NSApplication.shared) == .terminateLater)
        #expect(await waitUntil { replies == [false, true] })
        #expect(capturedKinds == [.quit, .quit])
        #expect(f.delegate.lastQuitDecision == .quitAnyway)

        // Release single-item command and verify clean finish path does not prompt.
        await gate.signal()
        #expect(await waitUntil { !model.hasActiveFileCommand })
        #expect(f.delegate.applicationShouldTerminate(NSApplication.shared) == .terminateNow)
    }

    @Test("Single-item command finishing within quitWait quits cleanly without prompt")
    func quitSingleItemFinishesCleanly() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.coordinator.open([f.files.a])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 1 })
        #expect(await f.shown())

        let model = f.coordinator.controllers[0].model
        let gate = AsyncSemaphore()
        model.launchSingleCommand { await gate.wait() }
        #expect(model.hasActiveFileCommand)
        #expect(!model.batchRunner.isRunning)

        var replies: [Bool] = []
        var promptCalls = 0
        f.delegate.quitWait = .milliseconds(500)
        f.delegate.replyToTerminate = { replies.append($0) }
        f.delegate.quitPrompt = { _, _, _ in
            promptCalls += 1
            return .quitAnyway
        }

        #expect(f.delegate.applicationShouldTerminate(NSApplication.shared) == .terminateLater)
        await gate.signal()
        #expect(await waitUntil { replies == [true] })
        #expect(promptCalls == 0)
        #expect(f.delegate.lastQuitDecision == .finishedCleanly)
    }

    @Test("windowShouldClose waits for single-item command; keepWaiting keeps window open and closeAnyway closes it")
    func closeWindowSingleItemKeepWaitingAndQuitAnyway() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.coordinator.open([f.files.a])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 1 })
        #expect(await f.shown())

        let controller = f.coordinator.controllers[0]
        let model = controller.model
        let gate = AsyncSemaphore()
        model.launchSingleCommand { await gate.wait() }
        #expect(model.hasActiveFileCommand)
        #expect(!model.batchRunner.isRunning)

        var stayedOpenCount = 0
        var capturedKinds: [QuitPromptKind] = []
        controller.onStaysOpen = { stayedOpenCount += 1 }
        controller.quitWait = .milliseconds(80)
        controller.quitPrompt = { kind, _, _ in
            capturedKinds.append(kind)
            return .keepWaiting
        }

        controller.window.performClose(nil)
        #expect(controller.window.isVisible)
        #expect(await waitUntil { stayedOpenCount == 1 })
        #expect(capturedKinds == [.closeWindow])
        #expect(controller.lastQuitDecision == .keepWaiting)
        #expect(controller.window.isVisible)

        // Now user chooses Close Anyway; window closes immediately without waiting for gate.
        controller.quitPrompt = { kind, _, _ in
            capturedKinds.append(kind)
            return .quitAnyway
        }
        controller.window.performClose(nil)
        #expect(await waitUntil { !controller.window.isVisible })
        #expect(capturedKinds == [.closeWindow, .closeWindow])
        #expect(controller.lastQuitDecision == .quitAnyway)

        await gate.signal()
    }

    @Test("windowShouldClose closes cleanly without prompt when single-item command finishes within quitWait")
    func closeWindowSingleItemFinishesCleanly() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.coordinator.open([f.files.a])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 1 })
        #expect(await f.shown())

        let controller = f.coordinator.controllers[0]
        let model = controller.model
        let gate = AsyncSemaphore()
        model.launchSingleCommand { await gate.wait() }
        #expect(model.hasActiveFileCommand)
        #expect(!model.batchRunner.isRunning)

        var promptCalls = 0
        controller.quitWait = .milliseconds(500)
        controller.quitPrompt = { _, _, _ in
            promptCalls += 1
            return .quitAnyway
        }

        controller.window.performClose(nil)
        #expect(controller.window.isVisible)
        await gate.signal()
        #expect(await waitUntil { !controller.window.isVisible })
        #expect(promptCalls == 0)
        #expect(controller.lastQuitDecision == .finishedCleanly)
    }
}

/// Simple async gate used by `QuitFileCommandTests` to hold a single-item command open deterministically.
private actor AsyncSemaphore {
    private var signaled = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if signaled { return }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func signal() {
        signaled = true
        let toResume = waiters
        waiters.removeAll()
        for waiter in toResume {
            waiter.resume()
        }
    }
}
