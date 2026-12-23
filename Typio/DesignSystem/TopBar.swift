import AppKit
import SwiftUI

/// The translucent material behind the whole window: the sidebar and the margins
/// around the card are this one surface.
struct WindowMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// The bar across the top of the card. The system toolbar can only sit against
/// the window's top edge, so the bar is drawn here, with real Liquid Glass controls.
struct TopBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        GlassEffectContainer(spacing: Layout.TopBar.spacing) {
            HStack(spacing: Layout.TopBar.spacing) { content }
        }
        .padding(.horizontal, Layout.TopBar.inset)
        .padding(.top, Layout.TopBar.inset)
        .padding(.bottom, Layout.TopBar.spacing)
        .frame(maxWidth: .infinity)
    }
}

/// A screen's title and subtitle, at the leading end of the bar.
struct BarTitle: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .padding(.leading, Spacing.small)
    }
}

/// A Liquid Glass capsule that holds one or more bar buttons.
struct BarGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 0) { content }
            .padding(.horizontal, 3)
            .frame(height: Layout.TopBar.controlHeight)
            .floatingGlass(interactive: true)
    }
}

/// A button inside a `BarGroup`: label color on the glass, a soft wash on hover.
struct BarButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .padding(.horizontal, Spacing.medium)
            .frame(minWidth: 32, minHeight: Layout.TopBar.controlHeight - 6)
            .opacity(isEnabled ? 1 : 0.35)
            .background(wash(isPressed: configuration.isPressed), in: Capsule())
            .contentShape(Capsule())
            .onHover { isHovered = $0 }
    }

    private func wash(isPressed: Bool) -> Color {
        guard isEnabled, isPressed || isHovered else { return .clear }
        return Color(nsColor: .quaternaryLabelColor)
    }
}

/// An icon-only bar button.
struct BarIconButton: View {
    let title: LocalizedStringKey
    let symbol: String
    let help: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: Layout.TopBar.iconSize, weight: .medium))
                .accessibilityLabel(title)
        }
        .buttonStyle(BarButtonStyle())
        .help(help)
    }
}

/// An icon-only bar button that opens a menu.
struct BarMenu<Items: View>: View {
    let title: LocalizedStringKey
    let symbol: String
    let help: LocalizedStringKey
    @ViewBuilder var items: Items

    var body: some View {
        Menu {
            items
        } label: {
            Image(systemName: symbol)
                .font(.system(size: Layout.TopBar.iconSize, weight: .medium))
                .accessibilityLabel(title)
        }
        .menuStyle(.button)
        .buttonStyle(BarButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .help(help)
    }
}

/// The search field: a glass capsule with a magnifier, plain text and a clear button.
struct BarSearchField: View {
    @Binding var text: String
    let prompt: LocalizedStringKey
    var focus: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: Spacing.medium) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.body)
                .focused(focus)
                .onExitCommand { text = "" }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Spacing.large)
        .frame(height: Layout.TopBar.controlHeight)
        .frame(minWidth: Layout.TopBar.searchMinWidth, idealWidth: Layout.TopBar.searchIdealWidth, maxWidth: Layout.TopBar.searchMaxWidth)
        .floatingGlass()
    }
}
