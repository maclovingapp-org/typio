import SwiftUI
import TypioCore

/// One short, human explanation of a shortcut problem, shown under the field.
struct ShortcutIssueMessage: View {
    let issue: ShortcutIssue

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xSmall) {
            if let symbol {
                Image(systemName: symbol)
                    .foregroundStyle(issue.severity == .error ? StatusColor.critical : StatusColor.warning)
                    .imageScale(.small)
            }
            Text(issue.message)
                .foregroundStyle(issue.severity == .error && issue != .missing ? .red : .secondary)
                .lineLimit(3)
        }
        .font(Typography.message)
        .frame(maxWidth: Layout.Editor.fieldMaxWidth, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String? {
        issue == .missing ? nil : Symbol.warning
    }
}

extension ShortcutIssue {
    var message: String {
        switch self {
        case .missing:
            String(localized: "Add a shortcut to start using this snippet.")
        case .containsWhitespace:
            String(localized: "Shortcuts can’t contain spaces or line breaks.")
        case .duplicate(let other):
            String(localized: "“\(other.name)” already uses this shortcut.")
        case .shadowed(let other):
            String(localized: "“\(other.shortcut)” (\(other.name)) expands first, so this shortcut can never be typed.")
        case .shadows(let other):
            String(localized: "This expands before “\(other.shortcut)” (\(other.name)) can be typed.")
        case .tooShort:
            String(localized: "Very short shortcuts can expand by accident.")
        case .resemblesWord:
            String(localized: "Shortcuts that look like words may expand while you type. Try starting with a symbol such as ;")
        }
    }
}
