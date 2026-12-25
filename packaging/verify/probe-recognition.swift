// TEMPORARY (019 T132, R17): which compute device lets the accurate recognition work on the image of GitHub. Reverted after the trial.
import AppKit
import CoreML
import Vision

let mode = CommandLine.arguments[1]
let lines = ["안녕하세요, 이미지 뷰어입니다.", "The quick brown fox jumps over the lazy dog.", "주문 번호 Order 20261224"]
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1400, pixelsHigh: 500, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                              isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
NSColor.white.setFill()
NSRect(x: 0, y: 0, width: 1400, height: 500).fill()
(lines.joined(separator: "\n") as NSString).draw(at: NSPoint(x: 60, y: 100), withAttributes: [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black])
let image = bitmap.cgImage!

var request = RecognizeTextRequest()
request.recognitionLevel = .accurate
request.recognitionLanguages = [Locale.Language(identifier: "ko-KR"), Locale.Language(identifier: "en-US")]
request.usesLanguageCorrection = true
for (stage, devices) in request.supportedComputeStageDevices {
    print(mode, "stage", stage, "devices", devices.map { String(describing: $0) })
    let chosen = devices.first { device in
        switch device {
        case .cpu: mode == "cpu"
        case .gpu: mode == "gpu"
        default: false
        }
    }
    if mode != "default" {
        guard let chosen else { print(mode, "RESULT not offered"); exit(0) }
        request.setComputeDevice(chosen, for: stage)
    }
}
for attempt in 1...2 {
    let start = ContinuousClock.now
    do {
        let found = try await request.perform(on: image).compactMap { $0.topCandidates(1).first?.string }
        print(mode, "RESULT", attempt, found == lines ? "exact" : "different", found, start.duration(to: .now))
    } catch {
        print(mode, "RESULT", attempt, "error", String(reflecting: error), (error as NSError).domain, (error as NSError).code, (error as NSError).userInfo, start.duration(to: .now))
    }
}
