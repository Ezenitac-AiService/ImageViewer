// Asks macOS about a running app, without a permission for the screen or for the control of other apps.
// swift packaging/verify/window-probe.swift <pid>      prints the number of its windows on screen, and exits 0 only if it is >= 1
// swift packaging/verify/window-probe.swift <pid> end  asks it to quit, as ⌘Q does, and exits 0 only if macOS has sent that
// (specs/004-launch-reliability-refactor/contracts/release-verification-contract.md §2, 019 T164)
import AppKit

let arguments = CommandLine.arguments.dropFirst()
guard let pid = arguments.first.flatMap(Int32.init), arguments.count == 1 || Array(arguments.dropFirst()) == ["end"] else {
    FileHandle.standardError.write(Data("usage: window-probe.swift <pid> [end]\n".utf8))
    exit(2)
}
if arguments.count == 2 {
    exit(NSRunningApplication(processIdentifier: pid)?.terminate() == true ? 0 : 1)
}
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
let count = windows.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == pid }.count
print("onscreen=\(count)")
exit(count >= 1 ? 0 : 1)
