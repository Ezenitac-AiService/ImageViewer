import AppKit

/// What VoiceOver can reach in a view (`019` research R18). In a test process SwiftUI builds the tree only
/// while `AXEnhancedUserInterface` is set, which Apple does not document. A test therefore first requires a
/// control that it knows, so an empty tree fails.
@MainActor
enum AccessibilityTree {
    struct Element {
        let object: NSObject
        let label: String
        let role: NSAccessibility.Role?
        /// What a text shows.
        @MainActor var text: String? { AccessibilityTree.value(of: #selector(NSAccessibilityProtocol.accessibilityValue), in: object) as? String }
        /// In the coordinates of the screen.
        @MainActor var frame: CGRect? {
            let message = #selector(NSAccessibilityElementProtocol.accessibilityFrame)
            guard object.responds(to: message) else { return nil }
            typealias Frame = @convention(c) (NSObject, Selector) -> CGRect
            return unsafeBitCast(object.method(for: message), to: Frame.self)(object, message)
        }
        /// Presses it as VoiceOver does.
        @MainActor func press() -> Bool {
            let message = #selector(NSAccessibilityProtocol.accessibilityPerformPress)
            guard object.responds(to: message) else { return false }
            typealias Press = @convention(c) (NSObject, Selector) -> Bool
            return unsafeBitCast(object.method(for: message), to: Press.self)(object, message)
        }
    }

    /// The attribute counts for the whole process, so it is taken back afterwards.
    static func enabled<Result>(_ body: @MainActor () async throws -> Result) async rethrows -> Result {
        set(true)
        defer { set(false) }
        return try await body()
    }

    static func elements(in view: NSView) -> [Element] {
        var found: [Element] = []
        collect(view, depth: 0, into: &found)
        return found
    }

    private static func set(_ isOn: Bool) {
        NSApplication.shared.accessibilitySetValue(isOn, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
    }

    private static func collect(_ object: NSObject, depth: Int, into found: inout [Element]) {
        guard depth < 60 else { return }
        let label = [#selector(NSAccessibilityProtocol.accessibilityLabel), #selector(NSAccessibilityProtocol.accessibilityTitle)]
            .compactMap { value(of: $0, in: object) as? String }.first { !$0.isEmpty }
        let role = value(of: #selector(NSAccessibilityProtocol.accessibilityRole), in: object) as? String
        found.append(Element(object: object, label: label ?? "", role: role.map(NSAccessibility.Role.init(rawValue:))))
        var children = value(of: #selector(NSAccessibilityProtocol.accessibilityChildren), in: object) as? [Any] ?? []
        if children.isEmpty, let view = object as? NSView { children = view.subviews }
        for case let child as NSObject in children { collect(child, depth: depth + 1, into: &found) }
    }

    /// The elements of SwiftUI answer the messages of `NSAccessibilityProtocol` without declaring it.
    private static func value(of message: Selector, in object: NSObject) -> Any? {
        object.responds(to: message) ? object.perform(message)?.takeUnretainedValue() : nil
    }
}
