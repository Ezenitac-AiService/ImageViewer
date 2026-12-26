import Foundation
import IOSurface
@testable import ImageViewerCore
@testable import ImageViewerDecoderService
@testable import ImageViewerMacApp

/// Decodes with the real code of the helper in this process. A recognition waits until the test answers it.
final class RecognitionFlowTransport: DecoderXPCTransport, @unchecked Sendable {
    /// What all transports of one client share.
    final class Desk: @unchecked Sendable {
        struct Question {
            let source: RecognitionSource
            /// QR codes instead of text.
            var wantsCodes = false
            var answer: (Result<RecognizedText, any Error>) -> Void = { _ in }
            var answerCodes: (Result<[RecognizedCode], any Error>) -> Void = { _ in }
            /// These codes, and so many more whose content is not text.
            var answerUnreadable: ([RecognizedCode], Int) -> Void = { _, _ in }
        }
        /// Reads the image with the code of the helper instead of waiting for an answer.
        let reads: Bool
        private let lock = NSLock()
        private var _questions: [Question] = []
        private var _closed = 0
        private var _closingTime = Duration.zero
        /// How long a connection needs until it is closed.
        var closingTime: Duration { get { lock.withLock { _closingTime } } set { lock.withLock { _closingTime = newValue } } }
        var questions: [Question] { lock.withLock { _questions } }
        private var _afterDecoding: (@Sendable (Int) async -> Void)?
        /// Runs after a frame was decoded and before the app gets it.
        var afterDecoding: (@Sendable (_ frameIndex: Int) async -> Void)? { get { lock.withLock { _afterDecoding } } set { lock.withLock { _afterDecoding = newValue } } }
        /// How many recognitions were given up by closing their connection.
        var closed: Int { lock.withLock { _closed } }
        fileprivate func ask(_ question: Question) { lock.withLock { _questions.append(question) } }
        fileprivate func close() { lock.withLock { _closed += 1 } }

        init(reads: Bool = false) { self.reads = reads }

        func client() -> IsolatedDecoderClient { IsolatedDecoderClient { RecognitionFlowTransport(desk: self) } }
    }

    private let desk: Desk
    private let decoder = IsolatedImageDecoder()
    private let lock = NSLock()
    private var waiting: CheckedContinuation<any Sendable, any Error>?

    init(desk: Desk) { self.desk = desk }

    private func finish(_ result: Result<any Sendable, any Error>) -> Bool {
        let continuation = lock.withLock { () -> CheckedContinuation<any Sendable, any Error>? in
            defer { waiting = nil }
            return waiting
        }
        continuation?.resume(with: result)
        return continuation != nil
    }

    func recognizeText(generationID: UInt64, fileHandle: FileHandle, source: RecognitionSource, limits: ResourceLimits) async throws -> RecognitionReply {
        if desk.reads {
            return try await InProcessRecognitionTransport().recognizeText(generationID: generationID, fileHandle: fileHandle, source: source, limits: limits)
        }
        let reply = try await wait(.init(source: source, answer: { [weak self] result in
            _ = self?.finish(result.map { RecognitionReply(generationID: generationID, text: $0) })
        }))
        return reply as! RecognitionReply
    }

    func readCodes(generationID: UInt64, fileHandle: FileHandle, source: RecognitionSource, limits: ResourceLimits) async throws -> RecognizedCodesReply {
        let reply = try await wait(.init(source: source, wantsCodes: true, answerCodes: { [weak self] result in
            _ = self?.finish(result.map { RecognizedCodesReply(generationID: generationID, codes: $0) })
        }, answerUnreadable: { [weak self] codes, count in
            _ = self?.finish(.success(RecognizedCodesReply(generationID: generationID, codes: codes, unreadableCount: count)))
        }))
        return reply as! RecognizedCodesReply
    }

    private func wait(_ question: Desk.Question) async throws -> any Sendable {
        try await withCheckedThrowingContinuation { continuation in
            lock.withLock { waiting = continuation }
            desk.ask(question)
        }
    }

    func invalidate() async {
        // Not cancelled together with the caller.
        let time = desk.closingTime
        await Task.detached { try? await Task.sleep(for: time) }.value
        if finish(.failure(ViewerError.helperCrashed)) { desk.close() }
    }

    // MARK: Decoding

    private static func frame(_ surface: IOSurface?, _ data: Data?, _ code: NSNumber?) -> Result<IsolatedDecodedFrame, any Error> {
        guard let surface, let data, let metadata = try? JSONDecoder().decode(DecodedFrameMetadata.self, from: data) else {
            return .failure(code.flatMap { ViewerError(rawValue: $0.intValue) } ?? .decodeFailed)
        }
        return .success(IsolatedDecodedFrame(surface: surface, metadata: metadata))
    }
    func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        let frame = try await withCheckedThrowingContinuation { continuation in
            decoder.decodeFrame(generationID: generationID, fileHandle: fileHandle, frameIndex: frameIndex, maxPixelCount: limits.maxPixelCount,
                                maxCompressedBytes: limits.maxCompressedFileBytes, maxOutputBytes: limits.maxAnimationStreamBytes) { continuation.resume(with: Self.frame($0, $1, $2)) }
        }
        await desk.afterDecoding?(frameIndex)
        return frame
    }
    func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        let data = try JSONEncoder().encode(descriptor)
        let frame = try await withCheckedThrowingContinuation { continuation in
            decoder.decodeArchiveEntry(generationID: generationID, fileHandle: fileHandle, descriptorData: data, passwordData: passwordData,
                                       frameIndex: frameIndex, maxPixelCount: limits.maxPixelCount, maxOutputBytes: limits.maxAnimationStreamBytes) { continuation.resume(with: Self.frame($0, $1, $2)) }
        }
        await desk.afterDecoding?(0)
        return frame
    }
    func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.helperUnavailable }
    func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.helperUnavailable }
    func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata { throw ViewerError.helperUnavailable }
    func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult {
        do { return try ZipArchiveReader.indexArchive(fileHandle: fileHandle, maxEntries: maxEntries, sortMode: sortMode) } catch { throw ViewerError.decodeFailed }
    }
}

extension RecognizedText {
    /// Lines below each other, for tests that do not look at places.
    static func sample(_ lines: String...) -> RecognizedText {
        RecognizedText(lines: lines.enumerated().map { index, text in
            let (y, width) = (0.1 + 0.1 * Double(index), 0.8 / Double(max(text.count, 1)))
            return RecognizedTextLine(text: text, box: NormalizedQuad(x: 0.1, y: y, width: 0.8, height: 0.05),
                                      characterBoxes: (0..<text.count).map { NormalizedQuad(x: 0.1 + width * Double($0), y: y, width: width, height: 0.05) })
        })
    }
}
