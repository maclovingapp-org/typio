import AppKit
import SwiftUI
import TypioCore

/// A small floating glass bar for inserting `{{variables}}` at the cursor.
///
/// Date, Time and Clipboard open their options first; Option-click inserts
/// the default straight away. With the insertion point inside an existing
/// variable, the same buttons edit it instead.
struct VariableInsertBar: View {
    let controller: ContentEditorController

    @State private var session: Session?

    /// The variable whose options are showing, and the token being edited, if any.
    private struct Session: Equatable {
        let variable: SnippetVariable
        let editing: VariableToken?
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(SnippetVariable.allCases, id: \.self) { variable in
                Button {
                    open(variable)
                } label: {
                    Label(variable.title, systemImage: Symbol.variable(variable))
                }
                .help(variable.help)
                .popover(isPresented: isPresented(variable), arrowEdge: .top) {
                    VariableOptionsView(
                        variable: variable,
                        initial: session?.editing?.expression,
                        isEditing: session?.editing != nil,
                        onCommit: commit,
                        onCancel: { session = nil }
                    )
                }
            }
        }
        .buttonStyle(.accessoryBar)
        .labelStyle(.titleAndIcon)
        .controlSize(.small)
        .padding(Spacing.xSmall)
        .floatingGlass()
        .onChange(of: controller.editRequest) { _, request in
            guard let request, let variable = request.token.variable else { return }
            controller.editRequest = nil
            session = Session(variable: variable, editing: request.token)
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .typioDebugVariableOptions)) { notification in
            let argument = notification.object as? String ?? ""
            if let variable = SnippetVariable(rawValue: argument) {
                open(variable)
            } else if argument == "edit", let text = controller.textView?.string,
                      let token = VariableTokenizer.tokens(in: text).first(where: { $0.variable != nil }) {
                controller.requestEdit(of: token)
            }
        }
        #endif
    }

    private func open(_ variable: SnippetVariable) {
        let editing = controller.tokenAtSelection().flatMap { $0.variable == variable ? $0 : nil }
        guard variable.hasOptions, !NSEvent.modifierFlags.contains(.option) || editing != nil else {
            controller.insert(variable.token)
            return
        }
        session = Session(variable: variable, editing: editing)
    }

    private func commit(_ expression: VariableExpression) {
        let editing = session?.editing
        session = nil
        if let editing {
            controller.replace(editing, with: expression.token)
        } else {
            controller.insert(expression.token)
        }
    }

    private func isPresented(_ variable: SnippetVariable) -> Binding<Bool> {
        Binding(
            get: { session?.variable == variable },
            set: { if !$0, session?.variable == variable { session = nil } }
        )
    }
}

extension SnippetVariable {
    var title: String {
        switch self {
        case .date: String(localized: "Date")
        case .time: String(localized: "Time")
        case .clipboard: String(localized: "Clipboard")
        case .cursor: String(localized: "Cursor")
        }
    }

    /// Whether the bar shows options before inserting.
    var hasOptions: Bool { self != .cursor }

    var help: String {
        switch self {
        case .date: String(localized: "Insert today’s date. Choose a format or shift it by days, weeks or months. Option-click to insert \(token).")
        case .time: String(localized: "Insert the current time. Choose 12- or 24-hour and more. Option-click to insert \(token).")
        case .clipboard: String(localized: "Insert what’s on the clipboard, optionally changing its case or joining its lines. Option-click to insert \(token).")
        case .cursor: String(localized: "Insert \(token): the insertion point lands here after expanding")
        }
    }

    /// The context menu item for editing a variable in the text.
    var editMenuTitle: String? {
        switch self {
        case .date: String(localized: "Edit Date Format…")
        case .time: String(localized: "Edit Time Format…")
        case .clipboard: String(localized: "Edit Clipboard Options…")
        case .cursor: nil
        }
    }
}
