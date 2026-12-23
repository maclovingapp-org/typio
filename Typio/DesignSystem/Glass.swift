import SwiftUI

/// The single place Typio applies Liquid Glass.
///
/// Glass is reserved for the top bar, transient and floating surfaces (the variable
/// bar, Quick Search, popovers). Content areas stay opaque for readability.
/// The system glass material already adapts to Reduce Transparency and
/// Increase Contrast, so no manual fallback is needed on macOS 26 and later.
extension View {
    func floatingGlass(in shape: some Shape = Capsule(), interactive: Bool = false) -> some View {
        glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
    }
}
