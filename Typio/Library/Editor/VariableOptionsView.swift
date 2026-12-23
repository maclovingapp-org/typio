import SwiftUI
import TypioCore

/// Options for a variable before it's inserted: a format, a shift in time,
/// or a change to clipboard text, with a live preview of the result.
struct VariableOptionsView: View {
    let variable: SnippetVariable
    let isEditing: Bool
    let onCommit: (VariableExpression) -> Void
    let onCancel: () -> Void

    @State private var choice: FormatChoice
    @State private var customPattern: String
    @State private var shiftAmount: Int
    @State private var shiftUnit: DateOffset.Unit
    /// Offsets beyond the first, from hand-written tokens, kept as they were.
    private let extraOffsets: [DateOffset]
    @FocusState private var isPatternFocused: Bool

    init(
        variable: SnippetVariable,
        initial: VariableExpression?,
        isEditing: Bool,
        onCommit: @escaping (VariableExpression) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.variable = variable
        self.isEditing = isEditing
        self.onCommit = onCommit
        self.onCancel = onCancel

        let format = initial?.format
        let presets = FormatPreset.presets(for: variable)
        if let format, !presets.contains(where: { $0.format?.lowercased() == format.lowercased() }) {
            _choice = State(initialValue: .custom)
            _customPattern = State(initialValue: format)
        } else {
            let preset = presets.first { $0.format?.lowercased() == format?.lowercased() }
            _choice = State(initialValue: .preset(preset?.format))
            _customPattern = State(initialValue: "")
        }

        let offsets = initial?.offsets ?? []
        let first = offsets.first
        _shiftAmount = State(initialValue: first?.amount ?? 0)
        _shiftUnit = State(initialValue: first?.unit ?? (variable == .time ? .minute : .day))
        extraOffsets = Array(offsets.dropFirst())
    }

    enum FormatChoice: Hashable {
        case preset(String?)
        case custom
    }

    private var expression: VariableExpression {
        let format: String? = switch choice {
        case .preset(let format): format
        case .custom: customPattern
        }
        var offsets: [DateOffset] = []
        if variable.acceptsOffsets {
            offsets = [DateOffset(shiftAmount, shiftUnit)] + extraOffsets
        }
        return VariableExpression(variable, offsets: offsets, format: format)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xLarge) {
            Text(variable.optionsTitle)
                .font(.headline)

            PreviewBox(text: preview, caption: previewCaption)

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Spacing.large, verticalSpacing: Spacing.large) {
                GridRow {
                    Text(variable == .clipboard ? LocalizedStringKey("Text") : "Format")
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                    formatPicker
                }
                if choice == .custom {
                    GridRow {
                        Text("Pattern").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: Spacing.medium) {
                            TextField("Pattern", text: $customPattern, prompt: Text(variable == .time ? "HH:mm" : "d MMM yyyy"))
                                .textFieldStyle(.roundedBorder)
                                .font(Typography.fieldShortcut)
                                .autocorrectionDisabled()
                                .focused($isPatternFocused)
                                .onChange(of: customPattern) { _, pattern in
                                    let clean = String(pattern.filter { $0 != "{" && $0 != "}" && !$0.isNewline })
                                    if clean != pattern { customPattern = clean }
                                }
                            PatternReference(variable: variable)
                        }
                    }
                }
                if variable.acceptsOffsets {
                    GridRow {
                        Text("Adjust").foregroundStyle(.secondary)
                        shiftControls
                    }
                }
            }

            Text(expression.token)
                .font(.system(.subheadline, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .lineLimit(2)
                .help("This is what goes into your snippet. You can also type it by hand.")

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(isEditing ? "Update" : "Insert") { onCommit(expression) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        // Return in the pattern or amount field inserts, like the default button.
        .onSubmit { onCommit(expression) }
        .padding(Spacing.xxLarge)
        .frame(width: 380)
        .onChange(of: choice) { _, choice in
            if choice == .custom {
                if customPattern.isEmpty { customPattern = variable == .time ? "HH:mm" : "d MMM yyyy" }
                isPatternFocused = true
            }
        }
    }

    // MARK: Controls

    private var formatPicker: some View {
        Picker("Format", selection: $choice) {
            ForEach(visiblePresets) { preset in
                Text(label(for: preset)).tag(FormatChoice.preset(preset.format))
            }
            if variable != .clipboard {
                Divider()
                Text("Custom…").tag(FormatChoice.custom)
            }
        }
        .labelsHidden()
        .fixedSize()
    }

    private var shiftControls: some View {
        VStack(alignment: .leading, spacing: Spacing.xSmall) {
            HStack(spacing: Spacing.small) {
                TextField("Amount", value: $shiftAmount, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 64)
                    .onChange(of: shiftAmount) { _, amount in
                        let clamped = min(max(amount, -Self.shiftLimit), Self.shiftLimit)
                        if clamped != amount { shiftAmount = clamped }
                    }
                Stepper("Amount", value: $shiftAmount, in: -Self.shiftLimit...Self.shiftLimit)
                    .labelsHidden()
                Picker("Unit", selection: $shiftUnit) {
                    ForEach(units, id: \.self) { unit in
                        Text(unit.title).tag(unit)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            Text(shiftDescription)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private static let shiftLimit = 9_999

    private var units: [DateOffset.Unit] {
        var units: [DateOffset.Unit] = variable == .time ? [.minute, .hour, .day] : [.day, .week, .month, .year]
        if !units.contains(shiftUnit) { units.append(shiftUnit) }
        return units
    }

    // MARK: Preview

    /// Presets whose example differs from an earlier one: in many locales
    /// "12-hour" and the default look the same, for instance.
    private var visiblePresets: [FormatPreset] {
        var seen: Set<String> = []
        return FormatPreset.presets(for: variable).filter { preset in
            let isSelected = choice == .preset(preset.format)
            return seen.insert(label(for: preset)).inserted || isSelected
        }
    }

    private func label(for preset: FormatPreset) -> String {
        if let title = preset.title { return title }
        let example = SnippetRenderer.value(of: VariableExpression(variable, format: preset.format), context: Self.previewContext) ?? ""
        return preset.format == nil ? String(localized: "\(example) (Default)") : example
    }

    private var preview: String {
        SnippetRenderer.value(of: expression, context: Self.previewContext) ?? ""
    }

    private var previewCaption: String {
        guard variable == .clipboard else { return shiftDescription }
        let format: String? = if case .preset(let format) = choice { format } else { nil }
        return switch format.flatMap(ClipboardTransform.init(rawValue:)) {
        case nil: String(localized: "Inserted exactly as copied")
        case .trimmed: String(localized: "Removes spaces and blank lines at the start and end")
        case .singleline: String(localized: "Joins lines into one, separated by spaces")
        case .uppercase, .lowercase, .titlecase: String(localized: "Example with copied text")
        }
    }

    private var shiftDescription: String {
        guard shiftAmount != 0 else { return variable == .time ? String(localized: "Now") : String(localized: "Today") }
        var components = DateComponents()
        components.setValue(shiftAmount, for: shiftUnit.calendarComponent)
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .numeric
        return formatter.localizedString(from: components)
    }

    private static var previewContext: SnippetRenderContext {
        SnippetRenderContext(clipboard: String(localized: "quarterly report\nfor Q3"))
    }
}

// MARK: - Presets

private struct FormatPreset: Identifiable {
    /// The text after the colon, or `nil` for the default.
    let format: String?
    /// A fixed label; otherwise the menu shows a live example.
    var title: String?

    var id: String { format ?? "" }

    static func presets(for variable: SnippetVariable) -> [FormatPreset] {
        switch variable {
        case .date:
            [nil, "medium", "short", "full", "iso", "dd/MM/yyyy", "MM/dd/yyyy", "d MMM yyyy", "d MMMM yyyy", "EEE, d MMM yyyy", "EEEE", "MMMM yyyy"]
                .map { FormatPreset(format: $0) }
        case .time:
            [nil, "medium", "12h", "24h", "HH:mm:ss", "h:mm:ss a"]
                .map { FormatPreset(format: $0) }
        case .clipboard:
            [
                FormatPreset(format: nil, title: String(localized: "As Copied")),
                FormatPreset(format: ClipboardTransform.trimmed.rawValue, title: String(localized: "Trimmed")),
                FormatPreset(format: ClipboardTransform.singleline.rawValue, title: String(localized: "Single Line")),
                FormatPreset(format: ClipboardTransform.uppercase.rawValue, title: String(localized: "UPPERCASE")),
                FormatPreset(format: ClipboardTransform.lowercase.rawValue, title: String(localized: "lowercase")),
                FormatPreset(format: ClipboardTransform.titlecase.rawValue, title: String(localized: "Title Case")),
            ]
        case .cursor:
            []
        }
    }
}

// MARK: - Pieces

private struct PreviewBox: View {
    let text: String
    let caption: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xSmall) {
            Text(text.isEmpty ? " " : text)
                .font(.title3.weight(.medium))
                .lineLimit(3)
                .textSelection(.enabled)
            Text(caption)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.large)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Preview: \(text)")
    }
}

/// The pattern letters people reach for most, with live examples.
private struct PatternReference: View {
    let variable: SnippetVariable

    private var entries: [(String, String)] {
        let date = ["d", "dd", "EEE", "EEEE", "M", "MM", "MMM", "MMMM", "yy", "yyyy"]
        let time = ["h", "HH", "mm", "ss", "a", "d", "MMM", "EEE"]
        return (variable == .time ? time : date).map { ($0, example(for: $0)) }
    }

    private func example(for pattern: String) -> String {
        SnippetRenderer.value(of: VariableExpression(.date, format: pattern), context: SnippetRenderContext()) ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: Spacing.xSmall) {
                ForEach(entries, id: \.0) { pattern, example in
                    HStack(spacing: Spacing.small) {
                        Text(pattern)
                            .font(.system(.subheadline, design: .monospaced).weight(.medium))
                            .frame(width: 36, alignment: .leading)
                        Text(example)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            Text("Put other text in single quotes, like 'Week' w.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

extension SnippetVariable {
    var optionsTitle: String {
        switch self {
        case .date: String(localized: "Date Format")
        case .time: String(localized: "Time Format")
        case .clipboard: String(localized: "Clipboard Text")
        case .cursor: String(localized: "Cursor")
        }
    }
}

extension DateOffset.Unit {
    /// Plural unit names for the Adjust menu.
    var title: String {
        switch self {
        case .minute: String(localized: "minutes")
        case .hour: String(localized: "hours")
        case .day: String(localized: "days")
        case .week: String(localized: "weeks")
        case .month: String(localized: "months")
        case .year: String(localized: "years")
        }
    }

    fileprivate var calendarComponent: Calendar.Component {
        switch self {
        case .minute: .minute
        case .hour: .hour
        case .day: .day
        case .week: .weekOfMonth
        case .month: .month
        case .year: .year
        }
    }
}
