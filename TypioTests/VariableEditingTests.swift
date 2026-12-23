import AppKit
import Testing
import TypioCore
@testable import Typio

@MainActor
@Suite("Editing variables in the content editor")
struct VariableEditingTests {
    let textView = NSTextView()
    let controller = ContentEditorController()

    init() {
        textView.allowsUndo = true
        controller.textView = textView
    }

    private func set(_ text: String, selection: NSRange) {
        textView.string = text
        textView.setSelectedRange(selection)
    }

    @Test func caretInsideAVariableFindsIt() {
        set("Due {{date +7d:iso}} ok", selection: NSRange(location: 8, length: 0))
        let token = controller.tokenAtSelection()
        #expect(token?.variable == .date)
        #expect(token?.range == NSRange(location: 4, length: 16))
    }

    @Test func caretAtTheEdgesDoesNot() {
        // Right after a variable you'd expect the button to insert another one.
        set("{{date}}", selection: NSRange(location: 8, length: 0))
        #expect(controller.tokenAtSelection() == nil)
        set("{{date}}", selection: NSRange(location: 0, length: 0))
        #expect(controller.tokenAtSelection() == nil)
    }

    @Test func selectingTheWholeVariableFindsIt() {
        set("a {{time:24h}} b", selection: NSRange(location: 2, length: 12))
        #expect(controller.tokenAtSelection()?.variable == .time)
    }

    @Test func selectionReachingPastTheVariableDoesNot() {
        set("a {{time}} b", selection: NSRange(location: 3, length: 9))
        #expect(controller.tokenAtSelection() == nil)
    }

    @Test func unknownVariablesAreNotEditable() {
        set("{{mood}} {{date +3q}}", selection: NSRange(location: 3, length: 0))
        #expect(controller.tokenAtSelection() == nil)
        textView.setSelectedRange(NSRange(location: 12, length: 0))
        #expect(controller.tokenAtSelection() == nil)
    }

    @Test func replacingUpdatesTheVariableInPlace() throws {
        set("Due {{date}}.", selection: NSRange(location: 6, length: 0))
        let token = try #require(controller.tokenAtSelection())
        controller.replace(token, with: VariableExpression(.date, offsets: [DateOffset(7, .day)], format: "dd/MM/yyyy").token)
        #expect(textView.string == "Due {{date +7d:dd/MM/yyyy}}.")
    }

    @Test func replacingAfterTheTextChangedInsertsInstead() throws {
        set("{{date}} x", selection: NSRange(location: 3, length: 0))
        let token = try #require(controller.tokenAtSelection())
        textView.string = "hello x"
        textView.setSelectedRange(NSRange(location: 7, length: 0))
        controller.replace(token, with: "{{date:iso}}")
        #expect(textView.string == "hello x{{date:iso}}")
    }

    @Test func requestingAnEditSelectsTheVariable() throws {
        set("Hi {{clipboard:uppercase}}", selection: NSRange(location: 0, length: 0))
        let token = try #require(VariableTokenizer.tokens(in: textView.string).first)
        controller.requestEdit(of: token)
        #expect(textView.selectedRange() == token.range)
        #expect(controller.editRequest?.token == token)
    }
}
