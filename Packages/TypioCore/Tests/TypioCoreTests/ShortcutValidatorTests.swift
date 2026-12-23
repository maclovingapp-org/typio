import Foundation
import Testing
@testable import TypioCore

@Suite("Shortcut validation")
struct ShortcutValidatorTests {
    let validator = ShortcutValidator()

    private func candidate(_ shortcut: String, _ trigger: ExpansionTrigger = .immediate, name: String = "Snippet") -> ShortcutCandidate {
        ShortcutCandidate(id: UUID(), name: name, shortcut: shortcut, trigger: trigger)
    }

    @Test func emptyShortcutIsMissing() {
        #expect(validator.issues(for: candidate(""), among: []) == [.missing])
    }

    @Test func distinctShortcutHasNoIssues() {
        let email = candidate("/email")
        let thanks = candidate("/thanks")
        #expect(validator.issues(for: email, among: [email, thanks]).isEmpty)
    }

    @Test func whitespaceIsAnError() {
        let issues = validator.issues(for: candidate("/my email"), among: [])
        #expect(issues.contains(.containsWhitespace))
        #expect(issues.first?.severity == .error)
    }

    @Test func exactDuplicateIsAnError() {
        let existing = candidate("/email", name: "Work Email")
        let new = candidate("/email")
        #expect(validator.issues(for: new, among: [existing, new]) == [.duplicate(of: existing)])
    }

    @Test func duplicatesRespectCaseSensitivity() {
        let existing = candidate("/Email")
        let new = candidate("/email")
        #expect(validator.issues(for: new, among: [existing]).isEmpty)

        let insensitive = ShortcutValidator(isCaseSensitive: false)
        #expect(insensitive.issues(for: new, among: [existing]) == [.duplicate(of: existing)])
    }

    @Test func immediatePrefixShadowsLongerShortcuts() {
        let email = candidate("/email", .immediate)
        for longer in ["/email1", "/email-test"] {
            let other = candidate(longer, .space)
            #expect(validator.issues(for: other, among: [email]) == [.shadowed(by: email)])
            #expect(validator.issues(for: email, among: [other]) == [.shadows(other)])
        }
    }

    @Test func delimitedPrefixesDoNotConflict() {
        let email = candidate("/email", .space)
        let email1 = candidate("/email1", .space)
        #expect(validator.issues(for: email, among: [email1]).isEmpty)
        #expect(validator.issues(for: email1, among: [email]).isEmpty)
    }

    @Test func shortShortcutWarns() {
        let issues = validator.issues(for: candidate("/a"), among: [])
        #expect(issues == [.tooShort])
        #expect(issues.allSatisfy { $0.severity == .warning })
    }

    @Test func wordLikeShortcutWarns() {
        #expect(validator.issues(for: candidate("thanks"), among: []) == [.resemblesWord])
        #expect(validator.issues(for: candidate(";thanks"), among: []).isEmpty)
    }

    @Test func unicodeAndEmojiShortcutsAreValid() {
        let emoji = candidate(":party🎉")
        let accented = candidate("/café")
        let japanese = candidate("/ありがとう")
        #expect(validator.issues(for: emoji, among: [accented, japanese]).isEmpty)
        #expect(validator.issues(for: accented, among: [emoji, japanese]).isEmpty)
    }

    @Test func conflictingIDsFindsDuplicatesAndShadowedShortcuts() {
        let email = candidate("/email", .immediate)
        let email1 = candidate("/email1", .space)
        let duplicateA = candidate("/thanks")
        let duplicateB = candidate("/thanks")
        let fine = candidate("/meet")
        let ids = validator.conflictingIDs(in: [email, email1, duplicateA, duplicateB, fine])
        #expect(ids == [email1.id, duplicateA.id, duplicateB.id])
    }

    @Test func singleCharacterImmediateShortcutShadowsEverythingAfterIt() {
        let slash = candidate("/", .immediate)
        let email = candidate("/email", .space)
        #expect(validator.conflictingIDs(in: [slash, email]) == [email.id])
    }
}
