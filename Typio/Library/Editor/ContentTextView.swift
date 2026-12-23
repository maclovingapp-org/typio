import AppKit
import SwiftUI
import TypioCore

/// Lets SwiftUI controls act on the AppKit text view (inserting variables, focusing).
@MainActor
@Observable
final class ContentEditorController {
    @ObservationIgnored weak var textView: NSTextView?

    /// A variable the user asked to edit from the text itself (its context
    /// menu). The variable bar picks this up and shows the options.
    var editRequest: VariableEditRequest?

    /// Inserts at the insertion point, replacing any selection, as one undoable edit.
    func insert(_ string: String) {
        guard let textView, textView.isEditable else { return }
        textView.window?.makeFirstResponder(textView)
        textView.insertText(string, replacementRange: textView.selectedRange())
    }

    func focus() {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
    }

    /// The variable the insertion point is inside, or that the selection
    /// covers, so its options can be edited instead of inserting another.
    func tokenAtSelection() -> VariableToken? {
        guard let textView else { return nil }
        let selection = textView.selectedRange()
        guard let token = VariableTokenizer.token(at: selection.location, in: textView.string),
              token.variable != nil,
              selection.length > 0 || selection.location > token.range.location,
              NSMaxRange(selection) <= NSMaxRange(token.range)
        else { return nil }
        return token
    }

    /// Replaces a variable as one undoable edit. If the text changed since the
    /// token was found, the new one is inserted at the insertion point instead.
    func replace(_ token: VariableToken, with string: String) {
        guard let textView, textView.isEditable else { return }
        let text = textView.string as NSString
        guard NSMaxRange(token.range) <= text.length,
              VariableTokenizer.tokens(in: text.substring(with: token.range)).first?.expression == token.expression
        else { return insert(string) }
        textView.window?.makeFirstResponder(textView)
        textView.insertText(string, replacementRange: token.range)
    }

    /// Selects the variable, so it's clear which one is being edited, and asks
    /// the variable bar to show its options.
    func requestEdit(of token: VariableToken) {
        textView?.setSelectedRange(token.range)
        editRequest = VariableEditRequest(token: token)
    }
}

struct VariableEditRequest: Equatable {
    let id = UUID()
    let token: VariableToken
}

/// The snippet content editor.
///
/// Built on `NSTextView` rather than `TextEditor` for native undo grouping,
/// the find bar, precise insets and live `{{variable}}` highlighting.
/// Smart quotes, dashes and text replacement are off: snippets are often
/// code, URLs or addresses and must expand exactly as typed.
struct ContentTextView: NSViewRepresentable {
    /// Identifies the snippet being edited. When it changes the text view is
    /// reused, but its undo history is cleared so ⌘Z can't reach the previous snippet.
    let documentID: UUID
    @Binding var text: String
    var isEditable: Bool
    var bottomInset: CGFloat
    let controller: ContentEditorController

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, documentID: documentID, controller: controller)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        scrollView.autohidesScrollers = true
        scrollView.automaticallyAdjustsContentInsets = false

        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
        configure(textView)
        textView.delegate = context.coordinator
        textView.string = text
        if let storage = textView.textStorage {
            ContentStyler.restyle(storage, in: NSRange(location: 0, length: storage.length))
        }
        controller.textView = textView
        return scrollView
    }

    /// The editor fills whatever space it's offered and never asks for more,
    /// so long content scrolls instead of pushing the window taller.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: Layout.Editor.minWidth, height: 120))
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.text = $text
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: bottomInset, right: 0)

        guard let textView = scrollView.documentView as? NSTextView else { return }
        controller.textView = textView
        textView.isEditable = isEditable

        if context.coordinator.documentID != documentID {
            context.coordinator.documentID = documentID
            textView.undoManager?.removeAllActions(withTarget: textView)
            if let storage = textView.textStorage {
                textView.undoManager?.removeAllActions(withTarget: storage)
            }
            textView.string = text
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            textView.scroll(.zero)
            if let storage = textView.textStorage {
                ContentStyler.restyle(storage, in: NSRange(location: 0, length: storage.length))
            }
            return
        }

        // Only replace the text when it changed outside the editor (undo of a
        // model change, for instance) so the selection survives normal typing.
        if textView.string != text {
            textView.string = text
            if let storage = textView.textStorage {
                ContentStyler.restyle(storage, in: NSRange(location: 0, length: storage.length))
            }
        }
    }

    private func configure(_ textView: NSTextView) {
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.isContinuousSpellCheckingEnabled = true
        textView.textContainerInset = NSSize(
            width: Layout.Editor.horizontalInset,
            height: Layout.Editor.contentVerticalInset
        )
        textView.textContainer?.lineFragmentPadding = 0
        textView.font = Typography.Editor.body
        textView.textColor = .labelColor
        textView.insertionPointColor = .controlAccentColor
        textView.typingAttributes = ContentStyler.baseAttributes
        textView.setAccessibilityLabel(String(localized: "Snippet content"))
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        var documentID: UUID
        let controller: ContentEditorController
        /// The range the pending edit will occupy, so only affected lines are restyled.
        private var pendingEditRange: NSRange?
        /// The variable under the pointer when the context menu opened.
        private var menuToken: VariableToken?

        init(text: Binding<String>, documentID: UUID, controller: ContentEditorController) {
            self.text = text
            self.documentID = documentID
            self.controller = controller
        }

        /// Adds "Edit Date Format…" and friends when right-clicking a variable.
        func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
            menuToken = nil
            guard view.isEditable,
                  let token = VariableTokenizer.token(at: charIndex, in: view.string),
                  let title = token.variable?.editMenuTitle
            else { return menu }
            menuToken = token
            let item = NSMenuItem(title: title, action: #selector(editVariable), keyEquivalent: "")
            item.target = self
            menu.insertItem(item, at: 0)
            menu.insertItem(.separator(), at: 1)
            return menu
        }

        @objc private func editVariable() {
            guard let menuToken else { return }
            controller.requestEdit(of: menuToken)
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
            let length = (replacementString as NSString?)?.length ?? 0
            pendingEditRange = NSRange(location: affectedCharRange.location, length: length)
            return true
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView, let storage = textView.textStorage else { return }
            let fullRange = NSRange(location: 0, length: storage.length)
            let edited = pendingEditRange.map { NSIntersectionRange($0, fullRange) } ?? fullRange
            pendingEditRange = nil
            ContentStyler.restyle(storage, in: edited)
            text.wrappedValue = textView.string
        }
    }
}

/// Applies the base text style and highlights `{{variables}}`.
@MainActor
enum ContentStyler {
    static var baseAttributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = Typography.Editor.lineHeightMultiple
        return [
            .font: Typography.Editor.body,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ]
    }

    private static func tokenAttributes(isKnown: Bool) -> [NSAttributedString.Key: Any] {
        [
            .font: Typography.Editor.token,
            .foregroundColor: isKnown ? NSColor.controlAccentColor : NSColor.secondaryLabelColor,
        ]
    }

    /// Restyles the whole lines touched by `range`. Tokens never span lines,
    /// so this stays proportional to the edit rather than the document.
    static func restyle(_ storage: NSTextStorage, in range: NSRange) {
        let string = storage.string as NSString
        let lineRange = string.lineRange(for: range)
        let lineText = string.substring(with: lineRange)

        storage.beginEditing()
        storage.setAttributes(baseAttributes, range: lineRange)
        for token in VariableTokenizer.tokens(in: lineText) {
            let tokenRange = NSRange(location: lineRange.location + token.range.location, length: token.range.length)
            storage.addAttributes(tokenAttributes(isKnown: token.variable != nil), range: tokenRange)
        }
        storage.endEditing()
    }
}
