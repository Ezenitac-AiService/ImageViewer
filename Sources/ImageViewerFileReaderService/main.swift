import Foundation
import ImageViewerCore
import Synchronization

/// Standalone read-only XPC service (`FileReaderService.xpc`, `027` R3, T060).
/// Every question runs on a dedicated `Thread` so a silent volume never blocks other requests
/// or prevents the main app from quitting and relaunching.
/// Zero write, move, delete, image-parsing, or Vision calls live in this target.
final class FileReaderService: NSObject, ImageViewerFileReaderXPCProtocol, NSXPCListenerDelegate, @unchecked Sendable {
    private struct ServiceState {
        var nextCopyID: UInt64 = 1
        var keptHandles: [UInt64: FileHandle] = [:]
        var activeAccesses: [UInt64: URL] = [:]
    }

    private let state = Mutex<ServiceState>(ServiceState())

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.exportedInterface = NSXPCInterface(with: ImageViewerFileReaderXPCProtocol.self)
        newConnection.exportedObject = self
        newConnection.resume()
        return true
    }

    func itemKind(
        bookmark: Data,
        targetPath: String,
        reply: @escaping (String?, String?, String?, NSNumber?) -> Void
    ) {
        let replyBox = SendableBox(reply)
        Thread {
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
        }.start()
    }

    func listFolder(
        bookmark: Data,
        targetPath: String,
        recursive: Bool,
        sortModeRaw: String,
        reply: @escaping (Data?, NSNumber?) -> Void
    ) {
        let replyBox = SendableBox(reply)
        Thread {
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
        }.start()
    }

    func openFile(
        bookmark: Data,
        targetPath: String,
        reply: @escaping (FileHandle?, Data?, NSNumber?, NSNumber?) -> Void
    ) {
        let replyBox = SendableBox(reply)
        Thread { [self] in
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
        }.start()
    }

    func releaseFileCopy(copyID: UInt64, reply: @escaping () -> Void) {
        let replyBox = SendableBox(reply)
        Thread { [self] in
            let handle = state.withLock { s in s.keptHandles.removeValue(forKey: copyID) }
            try? handle?.close()
            replyBox.value()
        }.start()
    }

    func fileState(
        bookmark: Data,
        targetPath: String,
        reply: @escaping (String?, NSNumber?) -> Void
    ) {
        let replyBox = SendableBox(reply)
        Thread {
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
        }.start()
    }

    func readLeadingBytes(
        bookmark: Data,
        targetPath: String,
        maxBytes: Int,
        reply: @escaping (Data?, NSNumber?) -> Void
    ) {
        let replyBox = SendableBox(reply)
        Thread {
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
        }.start()
    }

    func folderSize(
        bookmark: Data,
        targetPath: String,
        reply: @escaping (NSNumber?, NSNumber?) -> Void
    ) {
        let replyBox = SendableBox(reply)
        Thread {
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
        }.start()
    }

    func endAccess(accessID: UInt64, reply: @escaping () -> Void) {
        let replyBox = SendableBox(reply)
        Thread { [self] in
            let url = state.withLock { s in s.activeAccesses.removeValue(forKey: accessID) }
            url?.stopAccessingSecurityScopedResource()
            replyBox.value()
        }.start()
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
