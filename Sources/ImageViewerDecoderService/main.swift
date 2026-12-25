import Foundation
import ImageViewerCore

/// Embedded XPC helper entry point enforcing one-shot concrete leaf-UTI allowlisting
/// before accepting any IPC connections (`FR-002`, `FR-005`, `T010`).
final class ServiceDelegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.exportedInterface = DecoderXPCInterface.make()
        // One for each connection, so that closing one ends its recognition and no other work.
        let decoder = IsolatedImageDecoder()
        newConnection.exportedObject = decoder
        newConnection.invalidationHandler = { decoder.cancelRecognitions() }
        newConnection.interruptionHandler = { decoder.cancelRecognitions() }
        newConnection.resume()
        return true
    }
}

_ = FormatAllowlist.configureProcessWide()
let delegate = ServiceDelegate()
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
dispatchMain()
