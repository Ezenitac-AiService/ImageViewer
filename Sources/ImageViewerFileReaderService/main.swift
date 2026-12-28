import Foundation
import ImageViewerCore
import Synchronization

/// Bounded FIFO worker pool so burst or stalled volume requests cannot spawn unbounded OS threads.
private final class ReaderWorkerPool: @unchecked Sendable {
    private let maxWorkers: Int
    private let condition = NSCondition()
    private var queue: [@Sendable () -> Void] = []
    private var activeWorkers = 0

    init(maxWorkers: Int = 16) {
        self.maxWorkers = max(1, maxWorkers)
    }

    func submit(_ work: @escaping @Sendable () -> Void) {
        condition.lock()
        queue.append(work)
        if activeWorkers < maxWorkers {
            activeWorkers += 1
            let thread = Thread { [self] in workerLoop() }
            thread.name = "FileReaderService worker"
            thread.qualityOfService = .userInitiated
            thread.start()
        }
        condition.unlock()
    }

    private func workerLoop() {
        while true {
            condition.lock()
            if queue.isEmpty {
                activeWorkers -= 1
                condition.unlock()
                return
            }
            let job = queue.removeFirst()
            condition.unlock()
            job()
        }
    }
}

/// Standalone read-only XPC service (`FileReaderService.xpc`, `027` R3, T060).
/// Every question runs on a bounded worker pool so a silent volume never blocks other requests
/// or prevents the main app from quitting and relaunching.
/// Zero write, move, delete, image-parsing, or Vision calls live in this target.
final class FileReaderService: NSObject, ImageViewerFileReaderXPCProtocol, NSXPCListenerDelegate, @unchecked Sendable {
    private struct ServiceState {
        var nextCopyID: UInt64 = 1
        var keptHandles: [UInt64: FileHandle] = [:]
    }

    private let state = Mutex<ServiceState>(ServiceState())
    private let workerPool = ReaderWorkerPool(maxWorkers: 16)

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.exportedInterface = NSXPCInterface(with: ImageViewerFileReaderXPCProtocol.self)
        newConnection.exportedObject = self
        let closeLeakedHandles: @Sendable () -> Void = { [weak self] in
            self?.closeAllKeptHandles()
        }
        newConnection.invalidationHandler = closeLeakedHandles
        newConnection.interruptionHandler = closeLeakedHandles
        newConnection.resume()
        return true
    }

    private func closeAllKeptHandles() {
        let handles = state.withLock { s -> [FileHandle] in
            let all = Array(s.keptHandles.values)
            s.keptHandles.removeAll()
            return all
        }
        for handle in handles {
            try? handle.close()
        }
    }

    func itemKind(
        bookmark: Data,
        targetPath: String,
        reply: @escaping (String?, String?, String?, NSNumber?) -> Void
    ) {
        let replyBox = SendableBox(reply)
        workerPool.submit {
            do {
                let root = try DiskReading.resolveBookmark(bookmark)
                let started = root.startAccessingSecurityScopedResource()
                defer { if started { root.stopAccessingSecurityScopedResource() } }
                let (canonicalTarget, canonicalRoot) = try DiskReading.validateContainedPath(
                    targetPath: targetPath,
                    rootPath: root.path
                )
                let kind = try DiskReading.kind(targetPath: canonicalTarget, rootPath: canonicalRoot)
                replyBox.value(kind.rawValue, canonicalTarget, canonicalRoot, nil)
            } catch let error as DiskReadingError {
                replyBox.value(nil, nil, nil, NSNumber(value: error.rawValue))
            } catch {
                replyBox.value(nil, nil, nil, NSNumber(value: DiskReadingError.readFailed.rawValue))
            }
        }
    }

    func listFolder(
        bookmark: Data,
        targetPath: String,
        recursive: Bool,
        sortModeRaw: String,
        reply: @escaping (Data?, NSNumber?) -> Void
    ) {
        let replyBox = SendableBox(reply)
        workerPool.submit {
            do {
                let root = try DiskReading.resolveBookmark(bookmark)
                let started = root.startAccessingSecurityScopedResource()
                defer { if started { root.stopAccessingSecurityScopedResource() } }
                let sortMode = NaturalSortMode(rawValue: sortModeRaw) ?? .windowsCompatible
                let listing = try DiskReading.listFolder(
                    targetPath: targetPath,
                    rootPath: root.path,
                    recursive: recursive,
                    sortMode: sortMode
                )
                let encoded = try FileReaderReplyCodec.encode(listing)
                replyBox.value(encoded, nil)
            } catch let error as DiskReadingError {
                replyBox.value(nil, NSNumber(value: error.rawValue))
            } catch {
                replyBox.value(nil, NSNumber(value: DiskReadingError.readFailed.rawValue))
            }
        }
    }

    func openFile(
        bookmark: Data,
        targetPath: String,
        reply: @escaping (FileHandle?, Data?, NSNumber?, NSNumber?) -> Void
    ) {
        let replyBox = SendableBox(reply)
        workerPool.submit { [self] in
            do {
                let root = try DiskReading.resolveBookmark(bookmark)
                let started = root.startAccessingSecurityScopedResource()
                defer { if started { root.stopAccessingSecurityScopedResource() } }
                let opened = try DiskReading.openFile(targetPath: targetPath, rootPath: root.path)
                let snapshotData = try FileReaderReplyCodec.encode(opened.snapshot)
                let copyID = state.withLock { s -> UInt64 in
                    let id = s.nextCopyID
                    s.nextCopyID += 1
                    s.keptHandles[id] = opened.handle
                    return id
                }
                replyBox.value(opened.handle, snapshotData, NSNumber(value: copyID), nil)
            } catch let error as DiskReadingError {
                replyBox.value(nil, nil, nil, NSNumber(value: error.rawValue))
            } catch {
                replyBox.value(nil, nil, nil, NSNumber(value: DiskReadingError.readFailed.rawValue))
            }
        }
    }

    func releaseFileCopy(copyID: UInt64, reply: @escaping () -> Void) {
        let handle = state.withLock { s in s.keptHandles.removeValue(forKey: copyID) }
        try? handle?.close()
        reply()
    }

    func fileState(
        bookmark: Data,
        targetPath: String,
        reply: @escaping (String?, NSNumber?) -> Void
    ) {
        let replyBox = SendableBox(reply)
        workerPool.submit {
            do {
                let root = try DiskReading.resolveBookmark(bookmark)
                let started = root.startAccessingSecurityScopedResource()
                defer { if started { root.stopAccessingSecurityScopedResource() } }
                let result = DiskReading.fileState(targetPath: targetPath, rootPath: root.path)
                replyBox.value(result.rawValue, nil)
            } catch let error as DiskReadingError {
                replyBox.value(nil, NSNumber(value: error.rawValue))
            } catch {
                replyBox.value(nil, NSNumber(value: DiskReadingError.readFailed.rawValue))
            }
        }
    }

    func readLeadingBytes(
        bookmark: Data,
        targetPath: String,
        maxBytes: Int,
        reply: @escaping (Data?, NSNumber?) -> Void
    ) {
        let replyBox = SendableBox(reply)
        workerPool.submit {
            do {
                let root = try DiskReading.resolveBookmark(bookmark)
                let started = root.startAccessingSecurityScopedResource()
                defer { if started { root.stopAccessingSecurityScopedResource() } }
                let data = try DiskReading.readLeadingBytes(
                    targetPath: targetPath,
                    rootPath: root.path,
                    maxBytes: maxBytes
                )
                replyBox.value(data, nil)
            } catch let error as DiskReadingError {
                replyBox.value(nil, NSNumber(value: error.rawValue))
            } catch {
                replyBox.value(nil, NSNumber(value: DiskReadingError.readFailed.rawValue))
            }
        }
    }

    func folderSize(
        bookmark: Data,
        targetPath: String,
        reply: @escaping (NSNumber?, NSNumber?) -> Void
    ) {
        let replyBox = SendableBox(reply)
        workerPool.submit {
            do {
                let root = try DiskReading.resolveBookmark(bookmark)
                let started = root.startAccessingSecurityScopedResource()
                defer { if started { root.stopAccessingSecurityScopedResource() } }
                let sum = try DiskReading.folderSize(targetPath: targetPath, rootPath: root.path)
                replyBox.value(NSNumber(value: sum), nil)
            } catch let error as DiskReadingError {
                replyBox.value(nil, NSNumber(value: error.rawValue))
            } catch {
                replyBox.value(nil, NSNumber(value: DiskReadingError.readFailed.rawValue))
            }
        }
    }

    func endAccess(accessID: UInt64, reply: @escaping () -> Void) {
        reply()
    }
}

private struct SendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

let service = FileReaderService()
let listener = NSXPCListener.service()
listener.delegate = service
listener.resume()
