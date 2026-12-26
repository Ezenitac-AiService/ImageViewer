import AppKit
import ObjectiveC

/// Password AutoFill of macOS starts a view of another process as soon as a text field gets the focus. Its late reply raised an
/// exception on a background thread and ended the whole test run (`019` T149; crash reports of 2026-12-26). The runner is no
/// running application, so nothing brings that reply to the main thread. Only the tests go without it; the app keeps it.
@MainActor
enum PasswordAutoFill {
    /// Off for the rest of the process. `false` when macOS no longer has the method, which Apple does not document.
    static let isOff: Bool = {
        guard let type = NSClassFromString("NSAutoFillHeuristicController"),
              let method = class_getInstanceMethod(type, NSSelectorFromString("_showPasswordAutoFillIfNecessaryForView:withCompletionHandler:")) else { return false }
        let nothing: @convention(block) (AnyObject, AnyObject?, AnyObject?) -> Void = { _, _, _ in }
        method_setImplementation(method, imp_implementationWithBlock(nothing))
        return true
    }()
}
