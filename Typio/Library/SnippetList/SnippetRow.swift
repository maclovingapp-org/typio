import SwiftUI

/// A compact two-line row: name and shortcut, then a one-line content preview.
///
/// Drawn from a plain record rather than the SwiftData object, so rows cost
/// nothing to diff and SwiftUI skips the ones that didn't change.
struct SnippetRow: View, Equatable {
    let record: SnippetRecord
    let hasConflict: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxSmall) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.small) {
                Text(record.displayName)
                    .font(Typography.rowTitle)
                    .foregroundStyle(record.name.isEmpty ? .secondary : .primary)
                    .lineLimit(1)

                if record.isFavorite {
                    Image(systemName: Symbol.favoriteFilled)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }

                Spacer(minLength: Spacing.medium)

                if hasConflict {
                    Image(systemName: Symbol.conflict)
                        .font(.subheadline)
                        .foregroundStyle(StatusColor.critical)
                        .help("This shortcut conflicts with another snippet")
                        .accessibilityHidden(true)
                }

                // The shortcut keeps a readable share of the row; long names truncate first.
                Text(record.shortcut)
                    .font(Typography.rowShortcut)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: Layout.SnippetList.shortcutMaxWidth, alignment: .trailing)
                    .fixedSize(horizontal: record.shortcut.count <= 12, vertical: false)
                    .layoutPriority(1)
            }

            Text(record.content.isEmpty ? String(localized: "No content") : record.preview)
                .font(Typography.rowPreview)
                .foregroundStyle(record.content.isEmpty ? .tertiary : .secondary)
                .lineLimit(1)
        }
        .padding(.vertical, Layout.SnippetList.rowVerticalPadding)
        .opacity(record.isEnabled ? 1 : 0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: String {
        var parts = [record.displayName]
        if !record.shortcut.isEmpty { parts.append(String(localized: "shortcut \(record.shortcut)")) }
        if record.isFavorite { parts.append(String(localized: "favorite")) }
        if !record.isEnabled { parts.append(String(localized: "disabled")) }
        if hasConflict { parts.append(String(localized: "shortcut conflict")) }
        parts.append(record.preview)
        return parts.joined(separator: ", ")
    }
}
