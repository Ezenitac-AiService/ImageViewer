import AppKit
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("029 DisplayCapabilityMonitor Tests (US3)")
struct DisplayCapabilityMonitorTests {
    @MainActor
    @Test("Notification fires snapshot update and stop() removes all observers")
    func notificationUpdatesAndCleanup() async {
        let center = NotificationCenter()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        var received: [DisplayCapabilitySnapshot] = []
        let monitor = DisplayCapabilityMonitor(window: window, notificationCenter: center) { snapshot in
            received.append(snapshot)
        }
        monitor.start()

        let clock = ContinuousClock()
        let start = clock.now
        center.post(name: NSWindow.didChangeScreenProfileNotification, object: window)
        let elapsed = start.duration(to: clock.now)
        let elapsedMS = Double(elapsed.components.seconds) * 1000.0 + Double(elapsed.components.attoseconds) / 1e15
        #expect(received.count == 1)
        #expect(elapsedMS <= 250.0)

        monitor.stop()
        center.post(name: NSWindow.didChangeScreenProfileNotification, object: window)
        #expect(received.count == 1)
    }

    @MainActor
    @Test("updateDisplayCapability increments revision and updates model snapshot")
    func modelUpdateDisplayCapability() {
        let model = MacViewerModel()
        let before = model.displayChangeRevision
        let hdr = DisplayCapabilitySnapshot(screenID: 42, maxEDRHeadroom: 2.0, colorSpaceName: "Display P3")
        model.updateDisplayCapability(hdr)
        #expect(model.displayCapability == hdr)
        #expect(model.displayChangeRevision == before &+ 1)
        #expect(model.shouldDecodeToHDR == model.settings.hdrDisplayEnabled)

        let sdr = DisplayCapabilitySnapshot(screenID: 7, maxEDRHeadroom: 1.0, colorSpaceName: "sRGB")
        model.updateDisplayCapability(sdr)
        #expect(!model.shouldDecodeToHDR)
        #expect(model.displayChangeRevision == before &+ 2)
    }
}
