import SwiftUI

/// What to do while there is no picture. The canvas under it is black in the light appearance as well, where the color for
/// secondary text cannot be seen.
struct EmptyCanvasMessage: View {
    let text: String

    var body: some View {
        Text(text)
            .foregroundStyle(.white.opacity(0.7))
            .multilineTextAlignment(.center)
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
