import Carbon.HIToolbox
import Foundation
import OSLog
import Synchronization
import TypioCore

/// Replaces a typed shortcut with its snippet in the frontmost app.
///
/// Runs on its own serial queue so expansions never block typing or the UI,
/// and never overlap each other. The method depends on the app:
///
/// - Native text views: Accessibility replacement (see `AccessibilityTextReplacer`).
/// - Browsers, Electron apps and terminals, or when Accessibility can't do it:
///   delete the shortcut with Backspace, then paste through `ClipboardGuard`.
nonisolated final class TextInjector: Sendable {
    struct Job: Sendable {
        /// The snippet being inserted, for usage tracking.
        let snippetID: UUID
        /// The shortcut exactly as typed. Empty when inserting from Quick Search.
        let typed: String
        /// What replaces it.
        let text: String
        /// The delimiter the user pressed, re-sent after the text.
        let delimiter: Delimiter?
        /// Whether the shortcut's last keystroke still has to reach the app.
        let waitsForKeystroke: Bool
        let bundleIdentifier: String?
        /// Taken before the first change; lost if the keystroke monitor gave up waiting.
        var claim = ExpansionClaim()
    }

    private let queue = DispatchQueue(label: "app.typio.injector", qos: .userInteractive)
    private let keyboard = Mutex(SyntheticKeyboard())
    private let clipboard: ClipboardGuard
    private let logger = Logger(subsystem: "app.typio.Typio", category: "Injector")

    init(clipboard: ClipboardGuard) {
        self.clipboard = clipboard
    }

    func setPasteKeyCode(_ keyCode: CGKeyCode) {
        keyboard.withLock { $0.pasteKeyCode = keyCode }
    }

    /// Performs the expansion, then calls `completion` on the injector queue
    /// with how many characters it saved typing, or `nil` if nothing was
    /// inserted. Only that number leaves here, never the text.
    func perform(_ job: Job, completion: @escaping @Sendable (_ charactersSaved: Int?) -> Void) {
        queue.async { [self] in
            completion(insert(job))
        }
    }

    // MARK: - Strategy

    private func insert(_ job: Job) -> Int? {
        let keyboard = keyboard.withLock { $0 }
        let rendered = render(job.text)
        // The rendered text, without the delimiter the user typed themselves.
        var charactersSaved: Int { TypingSavings.charactersSaved(inserted: rendered.text, typed: job.typed) }
        let trailing = job.delimiter?.text ?? ""
        let text = rendered.text + trailing
        // Return and Tab act after the text (a new line, the next field), so a
        // {{cursor}} can't be honored without the key landing in the wrong place.
        let placesCaret = rendered.hasCaret && job.delimiter != .return && job.delimiter != .tab

        if Self.allowsAccessibility(job.bundleIdentifier) {
            let caret = placesCaret ? rendered.caretUTF16Offset : nil
            switch replaceWithAccessibility(job, text: text, caretOffset: caret) {
            case .replaced:
                resendKey(for: job.delimiter, with: keyboard)
                return charactersSaved
            case .abandoned:
                return nil
            case .secure, .mismatch:
                // Given up already: the delimiter has been let go with the rest.
                guard job.claim.commit() else { return nil }
                // Never guess: leave the text exactly as the user typed it.
                logger.notice("Skipped expansion in \(job.bundleIdentifier ?? "unknown app", privacy: .public): text before the caret didn't match")
                resendDelimiter(job.delimiter, with: keyboard)
                return nil
            case .unsupported:
                break
            }
        }

        // The clipboard first: it needs the main thread, which may be busy, and nothing
        // may be deleted if the monitor stops waiting for it.
        DispatchQueue.main.sync {
            MainActor.assumeIsolated { clipboard.placeTemporarily(text) }
        }
        guard job.claim.commit() else { return nil }
        keyboard.deleteBackward(job.typed.count)
        keyboard.paste()
        if placesCaret, let after = rendered.charactersAfterCaret {
            let presses = after + trailing.count
            // Very long tails would take visible time to walk back; leave the caret at the end.
            if presses > 0, presses <= Self.maximumCaretMoves {
                keyboard.press(CGKeyCode(kVK_LeftArrow), times: presses)
            }
        }
        resendKey(for: job.delimiter, with: keyboard)
        return charactersSaved
    }

    private static let maximumCaretMoves = 2_000

    /// Resolves variables. The clipboard is read here, before Typio might
    /// borrow it for pasting, and only when the snippet actually uses it.
    private func render(_ content: String) -> RenderedSnippet {
        var clipboardText: String?
        if SnippetRenderer.usesClipboard(content) {
            clipboardText = DispatchQueue.main.sync {
                MainActor.assumeIsolated { clipboard.currentText() }
            }
        }
        return SnippetRenderer.render(content, context: SnippetRenderContext(clipboard: clipboardText))
    }

    private func replaceWithAccessibility(_ job: Job, text: String, caretOffset: Int?) -> AccessibilityTextReplacer.Outcome {
        var outcome = AccessibilityTextReplacer.Outcome.unsupported
        for attempt in 0..<Self.accessibilityAttempts(for: job) {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.012) }
            outcome = AccessibilityTextReplacer.replace(typed: job.typed, with: text, caretOffset: caretOffset, commit: job.claim.commit)
            if outcome != .mismatch { break }
        }
        return outcome
    }

    /// How many times to read the text before the caret, 12 ms apart, before
    /// deciding it doesn't match. The shortcut's last characters may still be
    /// on their way to the app: an immediate shortcut's final keystroke, or,
    /// when typing fast, the letters just before a Space or Return. Without a
    /// typed shortcut (Quick Search) there is nothing to wait for.
    static func accessibilityAttempts(for job: Job) -> Int {
        job.typed.isEmpty ? 1 : 8
    }

    /// Return and Tab carry meaning beyond text (send, next field), so the
    /// key itself is re-sent once the expansion is in place.
    private func resendKey(for delimiter: Delimiter?, with keyboard: SyntheticKeyboard) {
        switch delimiter {
        case .return: keyboard.press(CGKeyCode(kVK_Return))
        case .tab: keyboard.press(CGKeyCode(kVK_Tab))
        case .space, .punctuation, nil: break
        }
    }

    /// When an expansion is abandoned, the delimiter the user typed still has to appear.
    private func resendDelimiter(_ delimiter: Delimiter?, with keyboard: SyntheticKeyboard) {
        guard let delimiter else { return }
        switch delimiter {
        case .space: keyboard.press(CGKeyCode(kVK_Space))
        case .return, .tab: resendKey(for: delimiter, with: keyboard)
        case .punctuation(let character): keyboard.type(String(character))
        }
    }

    // MARK: - App policy

    /// Apps whose text fields are web views, Electron or terminals. Accessibility
    /// edits there either don't work or bypass the app's own input handling.
    private static let pasteOnlyBundlePrefixes = [
        "com.apple.Safari", "com.google.Chrome", "org.chromium", "com.brave.Browser",
        "com.microsoft.edgemac", "org.mozilla.", "company.thebrowser.", "com.operasoftware.",
        "com.vivaldi.", "com.tinyspeck.slackmacgap", "com.microsoft.VSCode", "com.todesktop.",
        "com.hnc.Discord", "notion.id", "com.figma.", "com.apple.Terminal", "com.googlecode.iterm2",
        "dev.warp.", "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "io.alacritty",
    ]

    static func allowsAccessibility(_ bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return true }
        return !pasteOnlyBundlePrefixes.contains { bundleIdentifier.hasPrefix($0) }
    }
}
