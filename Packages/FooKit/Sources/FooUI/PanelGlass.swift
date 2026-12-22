import SwiftUI

public extension View {
    /// Glass for everything that floats above other apps. The tint keeps text
    /// readable on any content behind it.
    func panelGlass(in shape: some Shape) -> some View {
        glassEffect(.regular.tint(Color(nsColor: .windowBackgroundColor).opacity(0.6)), in: shape)
    }

    /// A neutral glass button. The accent color would otherwise fill it.
    func glassButton() -> some View {
        buttonStyle(.glass).tint(nil as Color?)
    }
}
