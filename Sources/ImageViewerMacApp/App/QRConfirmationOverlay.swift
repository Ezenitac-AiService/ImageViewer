import ImageViewerCore
import SwiftUI

/// Shows one QR code with what can be done with it (`019` FR-016, contract C9). The content is only text here.
struct CodeCard: View {
    let content: String
    /// Which of several codes this is, such as `2 / 3`.
    let position: String
    let canOpen: Bool
    let canStep: Bool
    let text: (String) -> String
    let step: (Int) -> Void
    let copy: () -> Void
    let open: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ShortScroll(maxHeight: 96) {
                Text(verbatim: content)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 8) {
                if canStep {
                    Button { step(-1) } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel(text("qr.previous")).help(text("qr.previous"))
                    Text(verbatim: position).font(.callout.monospacedDigit())
                    Button { step(1) } label: { Image(systemName: "chevron.right") }
                        .accessibilityLabel(text("qr.next")).help(text("qr.next"))
                }
                Spacer(minLength: 0)
                Button(text("qr.copy"), action: copy)
                if canOpen { Button(text("qr.open"), action: open) }
                Button(text("recognition.close"), action: close)
            }
        }
        .padding(14)
        .frame(width: 440)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
    }
}

/// As high as its content, which scrolls when it is higher than `maxHeight`.
struct ShortScroll<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView(.vertical) { content }
        }
        .frame(maxHeight: maxHeight)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The question itself, without the state of a window.
struct AddressQuestion: View {
    enum ChoiceButton: Hashable { case cancel, open }

    let host: String
    let address: String
    let isOpenFocused: Bool
    let text: (String) -> String
    let cancel: () -> Void
    let open: () -> Void

    @AccessibilityFocusState private var focusedButton: ChoiceButton?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text("qr.confirm.title")).font(.headline)
            VStack(alignment: .leading, spacing: 2) {
                Text(text("qr.confirm.host")).font(.caption).foregroundStyle(.secondary)
                // The end of a host name says whose it is.
                Text(verbatim: host).font(.title3.weight(.semibold)).lineLimit(2).truncationMode(.head)
            }
            .accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: 2) {
                Text(text("qr.confirm.address")).font(.caption).foregroundStyle(.secondary)
                ShortScroll(maxHeight: 96) {
                    Text(verbatim: address)
                        .font(.callout.monospaced())
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 12) {
                Spacer()
                Button(text("qr.confirm.cancel"), action: cancel)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.cancelAction)  // also when the question has lost the focus
                    .overlay(mark(!isOpenFocused))
                    .accessibilityFocused($focusedButton, equals: .cancel)
                Button(text("qr.confirm.open"), action: open)
                    .buttonStyle(.bordered)
                    .overlay(mark(isOpenFocused))
                    .accessibilityFocused($focusedButton, equals: .open)
            }
        }
        .padding(20)
        .frame(width: 420)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .onAppear { focusedButton = isOpenFocused ? .open : .cancel }
        .onChange(of: isOpenFocused) { _, isOpen in focusedButton = isOpen ? .open : .cancel }
    }

    private func mark(_ isShown: Bool) -> some View {
        RoundedRectangle(cornerRadius: 6).stroke(isShown ? Color.primary : .clear, lineWidth: 2)
    }
}

/// Asks before an address opens in the browser. `Return` and `Esc` cancel; the arrow keys and Tab mark the other
/// button (`019` FR-017).
struct QRConfirmationOverlay: View {
    @ObservedObject var model: MacViewerModel
    let question: AddressConfirmation

    @FocusState private var isFocused: Bool
    @AccessibilityFocusState private var isAccessibilityFocused: Bool

    var body: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea().contentShape(Rectangle()).onTapGesture {}
            AddressQuestion(
                host: question.host, address: question.url.absoluteString, isOpenFocused: question.isOpenFocused, text: model.localized,
                cancel: model.cancelOpeningAddress, open: model.openConfirmedAddress
            )
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(model.localized("qr.confirm.title"))
            .accessibilityFocused($isAccessibilityFocused)
            .onAppear {
                isFocused = true
                isAccessibilityFocused = true
            }
            .onKeyPress(phases: .down) { press in
                switch press.key {
                case .leftArrow, .rightArrow, .tab: model.toggleAddressChoice()
                case .return, .space: model.activateAddressChoice()
                case .escape: model.cancelOpeningAddress()
                default: return .ignored
                }
                return .handled
            }
        }
    }
}
