import Carbon.HIToolbox
import Foundation
import Testing
import TypioCore
@testable import Typio

@MainActor
@Suite("Secure Input")
struct SecureInputTests {
    let container = TestContainers.make()

    @Test func holderIsNamedFromItsProcess() {
        let holder = SecureInput.holder(processIdentifier: 42) { $0 == 42 ? "Google Chrome" : nil }
        #expect(holder == SecureInput.Holder(processIdentifier: 42, appName: "Google Chrome"))
    }

    @Test func unknownProcessStillMeansSecureInputIsOn() {
        let holder = SecureInput.holder(processIdentifier: 0) { _ in "never asked" }
        #expect(holder.appName == nil)
    }

    @Test func serviceReportsWhoHoldsSecureInputAndWhenItEnds() {
        let service = ExpansionService(container: container)
        let chrome = SecureInput.Holder(processIdentifier: 7, appName: "Google Chrome")
        var current: SecureInput.Holder? = chrome
        service.readSecureInput = { current }

        service.refreshSecureInput()
        #expect(service.secureInputHolder == chrome)
        #expect(!service.isExpanding)

        current = nil
        service.refreshSecureInput()
        #expect(service.secureInputHolder == nil)
    }

    /// The live check against this Mac: it must answer quickly and agree with macOS.
    @Test func liveCheckAgreesWithMacOS() {
        let clock = ContinuousClock()
        var holder: SecureInput.Holder?
        let elapsed = clock.measure { holder = SecureInput.current() }
        #expect((holder != nil) == IsSecureEventInputEnabled())
        #expect(elapsed < .milliseconds(50))
    }
}

@Suite("Accessibility retries")
struct AccessibilityRetryTests {
    private func job(typed: String, delimiter: Delimiter?) -> TextInjector.Job {
        TextInjector.Job(snippetID: UUID(), typed: typed, text: "Best regards", delimiter: delimiter,
                         waitsForKeystroke: delimiter == nil, bundleIdentifier: "com.apple.Notes")
    }

    /// Typing fast, the shortcut's last letters can still be on their way when
    /// Space arrives, so delimiter shortcuts wait for them as immediate ones do.
    @Test func typedShortcutsWaitForTheirLastLetters() {
        #expect(TextInjector.accessibilityAttempts(for: job(typed: "/br", delimiter: .space)) == 8)
        #expect(TextInjector.accessibilityAttempts(for: job(typed: "/br", delimiter: .return)) == 8)
        #expect(TextInjector.accessibilityAttempts(for: job(typed: "/br", delimiter: nil)) == 8)
    }

    @Test func quickSearchInsertsTryOnce() {
        #expect(TextInjector.accessibilityAttempts(for: job(typed: "", delimiter: nil)) == 1)
    }
}
