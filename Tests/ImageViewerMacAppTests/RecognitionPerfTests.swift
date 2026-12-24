import AppKit
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T072 (SC-005, Constitution: Responsiveness at scale).
@Suite("019 Recognition budget (T072)", .serialized, .takesTurns)
@MainActor
struct RecognitionPerfTests {
    /// macOS recognizes with the CPU only in a virtual machine, about ten times slower than on a Mac.
    private static var isVirtualMachine: Bool {
        var (value, size) = (Int32(0), MemoryLayout<Int32>.size)
        return sysctlbyname("kern.hv_vmm_present", &value, &size, nil, 0) == 0 && value == 1
    }

    /// SC-005 is `3 s` on a Mac. In a virtual machine, such as the runner of CI, this only notices that something is badly wrong.
    private static var timeLimit: Duration { max(PerfBudget.scaled(.seconds(3)), isVirtualMachine ? .seconds(30) : .zero) }

    @Test("A page of 12 megapixels is read in time, and the window responds meanwhile and while the result appears")
    func twelveMegapixels() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let folder = f.a.appendingPathComponent("page", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        // Sixty full lines, as on a scanned page.
        let lines = (0..<20).flatMap { _ in [RecognitionFixtureBuilder.korean[1], RecognitionFixtureBuilder.english[0], RecognitionFixtureBuilder.mixed[1]].map { "\($0) \($0)" } }
        try RecognitionFixtureBuilder.write(RecognitionFixtureBuilder.page(lines, size: CGSize(width: 4_000, height: 3_000), fontSize: 34), to: folder.appendingPathComponent("page.png"))
        let model = MacViewerModel(context: f.context, isolatedDecoderClient: RecognitionFlowTransport.Desk(reads: true).client(), trashOperator: f.trash, clipboardPresenter: RevealRecorder())
        model.openFolder(url: folder, persistBookmark: false, acquireSecurityScope: false)
        #expect(await waitUntil { model.currentSurface != nil })
        let overlay = RecognitionOverlayView(frame: CGRect(x: 0, y: 0, width: 1_200, height: 900))

        func read() async throws -> Int {
            model.recognizeText()
            #expect(await waitUntil(timeout: .seconds(60)) { model.recognition != .running(.quiet) && model.recognition != .running(.visible) && model.recognition != .running(.preparing) })
            let text = try #require(model.recognizedText, "\(model.gallery.notice?.text ?? "-")")
            overlay.show(text: text, selection: .all(of: text), imageSize: CGSize(width: 4_000, height: 3_000), transform: ViewTransform())
            let picture = try #require(overlay.bitmapImageRepForCachingDisplay(in: overlay.bounds))
            overlay.cacheDisplay(in: overlay.bounds, to: picture)
            return text.lines.count
        }
        // The system prepares recognition once; that run does not count.
        #expect(try await read() >= 55)

        let limits = (time: Self.timeLimit, block: PerfBudget.scaled(.milliseconds(100)))
        var best: (time: Duration, block: Duration)?
        try await MainActorProbe.attempts { number in
            let start = ContinuousClock.now
            let block = try await MainActorProbe.longestBlock { _ = try await read() }
            let time = start.duration(to: .now)
            print("PERF recognition of 12 MP: \(time), main actor blocked \(block) (attempt \(number), limit \(limits.time), virtual machine: \(Self.isVirtualMachine))")
            best = (min(best?.time ?? time, time), min(best?.block ?? block, block))
            return best.map { $0.time <= limits.time && $0.block <= limits.block } ?? false
        }
        let measured = try #require(best)
        #expect(measured.time <= limits.time)
        #expect(measured.block <= limits.block)
    }
}
