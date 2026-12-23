import SwiftUI

/// A quiet note at the bottom of the sidebar, shown only when expansion
/// isn't running. When everything works, it's not there at all.
struct ExpansionStatusView: View {
    @Environment(ExpansionService.self) private var expansion

    var body: some View {
        switch expansion.status {
        case .active:
            if let holder = expansion.secureInputHolder {
                StatusCard(
                    symbol: "lock",
                    title: "Secure Input is on",
                    message: SecureInputText.explanation(for: holder),
                    actionTitle: nil,
                    action: {}
                )
            }
        case .needsPermission:
            StatusCard(
                symbol: "hand.raised",
                title: "Needs Accessibility",
                message: "Allow Typio in System Settings to expand your shortcuts as you type.",
                actionTitle: "Open System Settings",
                action: expansion.permission.openSystemSettings
            )
        case .paused:
            StatusCard(
                symbol: Symbol.disable,
                title: "Expansion is paused",
                message: nil,
                actionTitle: "Resume",
                action: { expansion.isEnabled = true }
            )
        case .unavailable:
            StatusCard(
                symbol: Symbol.warning,
                title: "Expansion isn’t running",
                message: "Quit and reopen Typio to try again.",
                actionTitle: nil,
                action: {}
            )
        }
    }
}

private struct StatusCard: View {
    let symbol: String
    let title: LocalizedStringKey
    let message: LocalizedStringKey?
    let actionTitle: LocalizedStringKey?
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            Label(title, systemImage: symbol)
                .font(.headline)
            if let message {
                Text(message)
                    .font(Typography.message)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            if let actionTitle {
                Button(actionTitle, action: action)
                    .controlSize(.small)
                    .padding(.top, Spacing.xxSmall)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.large)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
        .padding(.horizontal, Spacing.large)
        .accessibilityElement(children: .contain)
    }
}
