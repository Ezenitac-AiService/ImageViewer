import Foundation
import ImageViewerCore

/// Embedded XPC helper entry point enforcing one-shot concrete leaf-UTI allowlisting
/// before accepting any IPC connections (`FR-002`, `FR-005`, `T010`).
final class ServiceDelegate: NSObject, NSXPCListenerDelegate {
    private let decoder = IsolatedImageDecoder()

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.exportedInterface = DecoderXPCInterface.make()
        newConnection.exportedObject = decoder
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
