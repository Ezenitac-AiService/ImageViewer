import Foundation
import OSLog

/// Writes one entry into the log of the system after the first picture was drawn, so that the launch check knows it without a
/// permission for the screen (`019` T164). The entry is always the same text: no name, no path, and nothing about the picture.
final class FirstPictureLog: Sendable {
    static let shared = FirstPictureLog()

    private let written = OSAllocatedUnfairLock(initialState: false)

    /// Can be called for every picture and from every thread.
    func pictureWasDrawn() {
        let isFirst = written.withLock { written in
            defer { written = true }
            return !written
        }
        guard isFirst else { return }
        Logger(subsystem: "com.ezenitac.imageviewer", category: "launch").notice("first picture drawn")
    }
}
