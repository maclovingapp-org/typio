import Foundation
import Testing
@testable import TypioCore

@Suite("Snippet variables")
struct SnippetRendererTests {
    /// 23 September 2026, 11:06 UTC.
    let context = SnippetRenderContext(
        date: Date(timeIntervalSince1970: 1_790_161_560),
        locale: Locale(identifier: "en_US"),
        timeZone: TimeZone(identifier: "UTC")!,
        calendar: Calendar(identifier: .gregorian),
        clipboard: "Quarterly report"
    )

    @Test func plainTextIsUnchanged() {
        let rendered = SnippetRenderer.render("hello@example.com", context: context)
        #expect(rendered.text == "hello@example.com")
        #expect(!rendered.hasCaret)
    }

    @Test func dateAndTime() {
        #expect(SnippetRenderer.render("{{date}}", context: context).text == "September 23, 2026")
        #expect(SnippetRenderer.render("Today is {{date}}.", context: context).text == "Today is September 23, 2026.")
        #expect(SnippetRenderer.render("{{time}}", context: context).text == "11:06\u{202F}AM")
    }

    @Test func dateFollowsTheLocale() {
        var german = context
        german.locale = Locale(identifier: "de_DE")
        #expect(SnippetRenderer.render("{{date}}", context: german).text == "23. September 2026")
    }

    @Test func clipboard() {
        #expect(SnippetRenderer.render("Regarding \"{{clipboard}}\",", context: context).text == "Regarding \"Quarterly report\",")
        var empty = context
        empty.clipboard = nil
        #expect(SnippetRenderer.render("[{{clipboard}}]", context: empty).text == "[]")
    }

    @Test func cursorIsRemovedAndLocated() {
        let rendered = SnippetRenderer.render("Hi {{cursor}},", context: context)
        #expect(rendered.text == "Hi ,")
        #expect(rendered.caretUTF16Offset == 3)
        #expect(rendered.charactersAfterCaret == 1)
    }

    @Test func cursorOffsetsCountEmojiCorrectly() {
        let rendered = SnippetRenderer.render("🎉 {{cursor}} 👍🏽!", context: context)
        #expect(rendered.text == "🎉  👍🏽!")
        #expect(rendered.caretUTF16Offset == 3)        // 🎉 is two UTF-16 units, plus a space
        #expect(rendered.charactersAfterCaret == 3)    // space, 👍🏽, !
    }

    @Test func onlyTheFirstCursorCounts() {
        let rendered = SnippetRenderer.render("a{{cursor}}b{{cursor}}c", context: context)
        #expect(rendered.text == "abc")
        #expect(rendered.caretUTF16Offset == 1)
    }

    @Test func cursorAfterOtherVariables() {
        let rendered = SnippetRenderer.render("{{date}}: {{cursor}}", context: context)
        #expect(rendered.text == "September 23, 2026: ")
        #expect(rendered.charactersAfterCaret == 0)
    }

    @Test func unknownVariablesStayVisible() {
        #expect(SnippetRenderer.render("{{mood}} and {{date}}", context: context).text == "{{mood}} and September 23, 2026")
    }

    @Test func multilineContentKeepsItsLines() {
        let rendered = SnippetRenderer.render("Best,\n{{cursor}}\nAlex", context: context)
        #expect(rendered.text == "Best,\n\nAlex")
        #expect(rendered.charactersAfterCaret == 5)
    }

    @Test func clipboardIsOnlyNeededWhenUsed() {
        #expect(SnippetRenderer.usesClipboard("Re: {{clipboard}}"))
        #expect(!SnippetRenderer.usesClipboard("{{date}}"))
    }
}

@Suite("Variable options")
struct VariableOptionsTests {
    /// 23 September 2026, 11:06 UTC, a Wednesday.
    let context = SnippetRenderContext(
        date: Date(timeIntervalSince1970: 1_790_161_560),
        locale: Locale(identifier: "en_US"),
        timeZone: TimeZone(identifier: "UTC")!,
        calendar: Calendar(identifier: .gregorian),
        clipboard: "  quarterly report\nfor Q3  "
    )

    private func render(_ content: String, locale: String? = nil) -> String {
        var context = context
        if let locale { context.locale = Locale(identifier: locale) }
        return SnippetRenderer.render(content, context: context).text
    }

    @Test func dateKeywords() {
        #expect(render("{{date:short}}") == "9/23/2026")
        #expect(render("{{date:medium}}") == "Sep 23, 2026")
        #expect(render("{{date:long}}") == "September 23, 2026")
        #expect(render("{{date:full}}") == "Wednesday, September 23, 2026")
        #expect(render("{{date:iso}}") == "2026-09-23")
        #expect(render("{{date:ISO}}") == "2026-09-23")
    }

    @Test func customDatePatterns() {
        #expect(render("{{date:dd/MM/yyyy}}") == "23/09/2026")
        #expect(render("{{date:MM/dd/yyyy}}") == "09/23/2026")
        #expect(render("{{date:d MMM yyyy}}") == "23 Sep 2026")
        #expect(render("{{date:EEEE}}") == "Wednesday")
        #expect(render("{{ date : d MMMM }}") == "23 September")
        #expect(render("{{date:'Week' w}}") == "Week 39")
    }

    @Test func customPatternsUseTheLocaleForNames() {
        #expect(render("{{date:d MMMM yyyy}}", locale: "fr_FR") == "23 septembre 2026")
        #expect(render("{{date:iso}}", locale: "ar_EG") == "2026-09-23")
    }

    @Test func timeKeywordsAndPatterns() {
        #expect(render("{{time:short}}") == "11:06\u{202F}AM")
        #expect(render("{{time:medium}}") == "11:06:00\u{202F}AM")
        #expect(render("{{time:24h}}") == "11:06")
        #expect(render("{{time:12h}}") == "11:06 AM")
        #expect(render("{{time:iso}}") == "11:06:00")
        #expect(render("{{time:HH:mm:ss}}") == "11:06:00")
    }

    @Test func offsetsShiftTheDate() {
        #expect(render("{{date +7d:iso}}") == "2026-09-30")
        #expect(render("{{date -1d:iso}}") == "2026-09-22")
        #expect(render("{{date-1d:iso}}") == "2026-09-22")
        #expect(render("{{date +2w:iso}}") == "2026-10-07")
        #expect(render("{{date +1mo:iso}}") == "2026-10-23")
        #expect(render("{{date +1 year:iso}}") == "2027-09-23")
        #expect(render("{{date +1mo +1d:iso}}") == "2026-10-24")
        #expect(render("{{time +90min:24h}}") == "12:36")
        #expect(render("{{time -2h:24h}}") == "09:06")
        #expect(render("{{date +1d}}") == "September 24, 2026")
    }

    @Test func monthOffsetsClampToTheEndOfShorterMonths() {
        var context = context
        context.date = Date(timeIntervalSince1970: 1_769_860_800) // 31 January 2026
        #expect(SnippetRenderer.render("{{date +1mo:iso}}", context: context).text == "2026-02-28")
    }

    @Test func clipboardTransforms() {
        #expect(render("{{clipboard:trimmed}}") == "quarterly report\nfor Q3")
        #expect(render("{{clipboard:singleline}}") == "quarterly report for Q3")
        #expect(render("{{clipboard:uppercase}}") == "  QUARTERLY REPORT\nFOR Q3  ")
        #expect(render("{{clipboard:lowercase}}") == "  quarterly report\nfor q3  ")
        #expect(render("{{clipboard:titlecase}}") == "  Quarterly Report\nFor Q3  ")
    }

    @Test func unusableOptionsAreLeftAsWritten() {
        #expect(render("{{clipboard:shout}}") == "{{clipboard:shout}}")
        #expect(render("{{clipboard +1d}}") == "{{clipboard +1d}}")
        #expect(render("{{cursor:here}}") == "{{cursor:here}}")
        #expect(render("{{date +3q}}") == "{{date +3q}}")
        #expect(render("{{date +1m}}") == "{{date +1m}}")
    }

    @Test func cursorStillWorksAlongsideOptions() {
        let rendered = SnippetRenderer.render("{{date:iso}} {{cursor}}!", context: context)
        #expect(rendered.text == "2026-09-23 !")
        #expect(rendered.caretUTF16Offset == 11)
    }

    @Test func expressionsRoundTripThroughTokens() {
        let expressions = [
            VariableExpression(.date),
            VariableExpression(.date, format: "dd/MM/yyyy"),
            VariableExpression(.date, offsets: [DateOffset(7, .day)], format: "iso"),
            VariableExpression(.time, offsets: [DateOffset(-2, .hour), DateOffset(30, .minute)], format: "HH:mm"),
            VariableExpression(.clipboard, format: "uppercase"),
            VariableExpression(.cursor),
        ]
        for expression in expressions {
            let tokens = VariableTokenizer.tokens(in: expression.token)
            #expect(tokens.count == 1)
            #expect(tokens.first?.expression == expression)
        }
        #expect(VariableExpression(.date).token == "{{date}}")
        #expect(VariableExpression(.date, offsets: [DateOffset(7, .day)], format: "d MMM").token == "{{date +7d:d MMM}}")
    }

    @Test func expressionsDropZeroOffsetsAndUnsafeFormatCharacters() {
        #expect(VariableExpression(.date, offsets: [DateOffset(0, .day)]).token == "{{date}}")
        #expect(VariableExpression(.date, format: "  {dd}\n  ").token == "{{date:dd}}")
        #expect(VariableExpression(.date, format: "   ").format == nil)
    }
}
