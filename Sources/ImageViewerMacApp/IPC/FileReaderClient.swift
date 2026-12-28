import Foundation
import ImageViewerCore
import Synchronization

/// Manages the XPC connection to `FileReaderService.xpc` (`027` R3, T006).
/// Contains zero automatic retries and zero fallback to in-process reading in production.
/// When the reader process ends or breaks, all in-flight requests fail with `.serviceUnavailable`,
/// and the next request creates a fresh connection.
public final class FileReaderClient: Sendable {
    public static let serviceName = "com.ezenitac.imageviewer.FileReaderService"
    public static let shared = FileReaderClient()

    private struct ConnectionState {
        var connection: NSXPCConnection?
        var generation: UInt64 = 0
        var inFlight: [UInt64: @Sendable (DiskReadingError) -> Void] = [:]
        var nextRequestID: UInt64 = 1
    }

    private let state = Mutex<ConnectionState>(ConnectionState())

    public init() {}

    private func currentProxy(
        failure: @escaping @Sendable (DiskReadingError) -> Void
    ) -> (proxy: ImageViewerFileReaderXPCProtocol, requestID: UInt64, generation: UInt64)? {
        let (connection, reqID, gen) = state.withLock { s -> (NSXPCConnection, UInt64, UInt64) in
            if let existing = s.connection {
                let id = s.nextRequestID
                s.nextRequestID += 1
                s.inFlight[id] = failure
                return (existing, id, s.generation)
            }
            s.generation += 1
            let gen = s.generation
            let conn = NSXPCConnection(serviceName: Self.serviceName)
            conn.remoteObjectInterface = NSXPCInterface(with: ImageViewerFileReaderXPCProtocol.self)
            conn.interruptionHandler = { [weak self] in
                self?.handleDisconnect(generation: gen)
            }
            conn.invalidationHandler = { [weak self] in
                self?.handleDisconnect(generation: gen)
            }
            conn.resume()
            s.connection = conn
            let id = s.nextRequestID
            s.nextRequestID += 1
            s.inFlight[id] = failure
            return (conn, id, gen)
        }

        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ [weak self] _ in
            self?.finishRequest(reqID, generation: gen, withError: .serviceUnavailable)
        }) as? ImageViewerFileReaderXPCProtocol else {
            finishRequest(reqID, generation: gen, withError: .serviceUnavailable)
            return nil
        }
        return (proxy, reqID, gen)
    }

    private func completeRequest(_ reqID: UInt64, generation: UInt64) {
        state.withLock { s in
            guard s.generation == generation else { return }
            s.inFlight.removeValue(forKey: reqID)
        }
    }

    private func finishRequest(_ reqID: UInt64, generation: UInt64, withError error: DiskReadingError) {
        let handler = state.withLock { s -> (@Sendable (DiskReadingError) -> Void)? in
            guard s.generation == generation else { return nil }
            return s.inFlight.removeValue(forKey: reqID)
        }
        handler?(error)
    }

    private func handleDisconnect(generation: UInt64) {
        let handlers = state.withLock { s -> [@Sendable (DiskReadingError) -> Void] in
            guard s.generation == generation else { return [] }
            let conn = s.connection
            s.connection = nil
            conn?.invalidate()
            let pending = Array(s.inFlight.values)
            s.inFlight.removeAll()
            return pending
        }
        for handler in handlers {
            handler(.serviceUnavailable)
        }
    }

    // MARK: - Protocol Calls

    public func itemKind(
        bookmark: Data,
        targetPath: String,
        completion: @escaping @Sendable (Result<(kind: DiskItemKind, canonicalPath: String, canonicalRoot: String), DiskReadingError>) -> Void
    ) {
        guard let call = currentProxy(failure: { completion(.failure($0)) }) else { return }
        call.proxy.itemKind(bookmark: bookmark, targetPath: targetPath) { [weak self] kindRaw, path, root, errNum in
            self?.completeRequest(call.requestID, generation: call.generation)
            if let errNum, let err = DiskReadingError(rawValue: errNum.intValue) {
                completion(.failure(err))
                return
            }
            guard let kindRaw, let kind = DiskItemKind(rawValue: kindRaw), let path, let root else {
                completion(.failure(.invalidReply))
                return
            }
            completion(.success((kind, path, root)))
        }
    }

    public func listFolder(
        bookmark: Data,
        targetPath: String,
        recursive: Bool,
        sortMode: NaturalSortMode,
        completion: @escaping @Sendable (Result<DiskReadingListingReply, DiskReadingError>) -> Void
    ) {
        guard let call = currentProxy(failure: { completion(.failure($0)) }) else { return }
        call.proxy.listFolder(bookmark: bookmark, targetPath: targetPath, recursive: recursive, sortModeRaw: sortMode.rawValue) { [weak self] data, errNum in
            self?.completeRequest(call.requestID, generation: call.generation)
            if let errNum, let err = DiskReadingError(rawValue: errNum.intValue) {
                completion(.failure(err))
                return
            }
            guard let data else {
                completion(.failure(.invalidReply))
                return
            }
            do {
                let decoded = try FileReaderReplyCodec.decode(DiskReadingListingReply.self, from: data)
                guard decoded.entries.count <= FileReaderLimits.maxEntries,
                      decoded.cards.count <= FileReaderLimits.maxEntries,
                      ContainerLocation.isCanonicalPath(decoded.canonicalPath, insideCanonicalRoot: decoded.canonicalRoot) else {
                    completion(.failure(.invalidReply))
                    return
                }
                completion(.success(decoded))
            } catch {
                completion(.failure(.invalidReply))
            }
        }
    }

    public func openFile(
        bookmark: Data,
        targetPath: String,
        completion: @escaping @Sendable (Result<(handle: FileHandle, snapshot: DiskFileSnapshot, copyID: UInt64), DiskReadingError>) -> Void
    ) {
        guard let call = currentProxy(failure: { completion(.failure($0)) }) else { return }
        call.proxy.openFile(bookmark: bookmark, targetPath: targetPath) { [weak self] handle, snapshotData, copyNum, errNum in
            self?.completeRequest(call.requestID, generation: call.generation)
            if let errNum, let err = DiskReadingError(rawValue: errNum.intValue) {
                completion(.failure(err))
                return
            }
            guard let handle, let snapshotData, let copyNum else {
                completion(.failure(.invalidReply))
                return
            }
            do {
                let snapshot = try FileReaderReplyCodec.decode(DiskFileSnapshot.self, from: snapshotData)
                guard snapshot.size >= 0 else {
                    try? handle.close()
                    self?.releaseFileCopy(copyID: copyNum.uint64Value)
                    completion(.failure(.invalidReply))
                    return
                }
                completion(.success((handle, snapshot, copyNum.uint64Value)))
            } catch {
                try? handle.close()
                self?.releaseFileCopy(copyID: copyNum.uint64Value)
                completion(.failure(.invalidReply))
            }
        }
    }

    public func releaseFileCopy(copyID: UInt64) {
        guard copyID != 0, let call = currentProxy(failure: { _ in }) else { return }
        call.proxy.releaseFileCopy(copyID: copyID) { [weak self] in
            self?.completeRequest(call.requestID, generation: call.generation)
        }
    }

    public func fileState(
        bookmark: Data,
        targetPath: String,
        completion: @escaping @Sendable (Result<DiskFileState, DiskReadingError>) -> Void
    ) {
        guard let call = currentProxy(failure: { completion(.failure($0)) }) else { return }
        call.proxy.fileState(bookmark: bookmark, targetPath: targetPath) { [weak self] stateRaw, errNum in
            self?.completeRequest(call.requestID, generation: call.generation)
            if let errNum, let err = DiskReadingError(rawValue: errNum.intValue) {
                completion(.failure(err))
                return
            }
            guard let stateRaw, let state = DiskFileState(rawValue: stateRaw) else {
                completion(.failure(.invalidReply))
                return
            }
            completion(.success(state))
        }
    }

    public func readLeadingBytes(
        bookmark: Data,
        targetPath: String,
        maxBytes: Int,
        completion: @escaping @Sendable (Result<Data, DiskReadingError>) -> Void
    ) {
        guard let call = currentProxy(failure: { completion(.failure($0)) }) else { return }
        call.proxy.readLeadingBytes(bookmark: bookmark, targetPath: targetPath, maxBytes: maxBytes) { [weak self] data, errNum in
            self?.completeRequest(call.requestID, generation: call.generation)
            if let errNum, let err = DiskReadingError(rawValue: errNum.intValue) {
                completion(.failure(err))
                return
            }
            guard let data, data.count <= FileReaderLimits.maxLeadingBytes else {
                completion(.failure(.invalidReply))
                return
            }
            completion(.success(data))
        }
    }

    public func folderSize(
        bookmark: Data,
        targetPath: String,
        completion: @escaping @Sendable (Result<Int64, DiskReadingError>) -> Void
    ) {
        guard let call = currentProxy(failure: { completion(.failure($0)) }) else { return }
        call.proxy.folderSize(bookmark: bookmark, targetPath: targetPath) { [weak self] sum, errNum in
            self?.completeRequest(call.requestID, generation: call.generation)
            if let errNum, let err = DiskReadingError(rawValue: errNum.intValue) {
                completion(.failure(err))
                return
            }
            guard let sum else {
                completion(.failure(.invalidReply))
                return
            }
            completion(.success(sum.int64Value))
        }
    }

    public func endAccess(accessID: UInt64) {
        guard accessID != 0, let call = currentProxy(failure: { _ in }) else { return }
        call.proxy.endAccess(accessID: accessID) { [weak self] in
            self?.completeRequest(call.requestID, generation: call.generation)
        }
    }
}
