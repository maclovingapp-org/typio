import Carbon.HIToolbox
import CoreGraphics
import Foundation
import OSLog
import Synchronization
import TypioCore

/// Watches keystrokes system-wide and expands shortcuts.
///
/// The event tap runs on its own high-priority thread, so typing never waits
/// on Typio's UI. Each keystroke is handled in microseconds: translate it,
/// feed the engine, and decide whether to let it through.
///
/// Privacy: keystrokes are never stored or logged. The engine's buffer holds
/// at most the longest shortcut plus one character, in memory only, and is
/// cleared on every click, app switch and navigation key.
nonisolated final class KeystrokeMonitor: @unchecked Sendable {
    // `@unchecked Sendable`: mutable state lives in `state` (a Mutex); the
    // tap and run loop are created and torn down on the tap thread only.

    private struct State {
        var engine = ExpansionEngine()
        var isEnabled = false
        var isFrontmostAppExcluded = false
        var isInputMethodComposing = false
        var frontmostBundleIdentifier: String?
        /// Keystrokes typed while an expansion is being inserted, replayed right after it.
        var held = HeldKeystrokes<HeldEvent>()
    }

    /// A private copy of a held keystroke. `@unchecked Sendable` is safe: the
    /// copy is created once, never mutated, and only replayed afterwards.
    private struct HeldEvent: @unchecked Sendable {
        let event: CGEvent
    }

    private enum Verdict {
        case pass
        case hold
        case release([HeldEvent])
        case expand(TextInjector.Job, swallow: Bool)
    }

    private let state = Mutex(State())
    private let injector: TextInjector
    private let logger = Logger(subsystem: "app.typio.Typio", category: "Keystrokes")

    /// Called on the injector queue after each expansion, with the snippet's id.
    var onExpansion: (@Sendable (_ snippetID: UUID, _ charactersSaved: Int) -> Void)?

    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?
    private var thread: Thread?

    init(injector: TextInjector) {
        self.injector = injector
    }

    // MARK: - Lifecycle

    /// Installs the event tap. Fails without Accessibility permission.
    func start() -> Bool {
        guard thread == nil else { return true }
        let ready = DispatchSemaphore(value: 0)
        let created = Mutex(false)

        let thread = Thread { [weak self] in
            guard let self else { ready.signal(); return }
            let mask = (1 << CGEventType.keyDown.rawValue)
                | (1 << CGEventType.leftMouseDown.rawValue)
                | (1 << CGEventType.rightMouseDown.rawValue)
                | (1 << CGEventType.otherMouseDown.rawValue)
            guard let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: CGEventMask(mask),
                callback: keystrokeTapCallback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            ) else {
                ready.signal()
                return
            }
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            let runLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(runLoop, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            self.tap = tap
            self.runLoop = runLoop
            created.withLock { $0 = true }
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "app.typio.keystrokes"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()

        guard created.withLock({ $0 }) else {
            logger.error("Couldn't create the keyboard event tap")
            return false
        }
        self.thread = thread
        return true
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            // Invalidating removes the tap; merely releasing it can leave it registered.
            CFMachPortInvalidate(tap)
        }
        if let runLoop { CFRunLoopStop(runLoop) }
        tap = nil
        runLoop = nil
        thread = nil
        state.withLock { $0.engine.reset() }
    }

    // MARK: - Configuration (called from the main thread)

    func update(matcher: ShortcutMatcher) {
        state.withLock { $0.engine.update(matcher: matcher) }
    }

    func setEnabled(_ isEnabled: Bool) {
        state.withLock {
            $0.isEnabled = isEnabled
            $0.engine.reset()
        }
    }

    func setFrontmostApp(bundleIdentifier: String?, isExcluded: Bool) {
        state.withLock {
            $0.frontmostBundleIdentifier = bundleIdentifier
            $0.isFrontmostAppExcluded = isExcluded
            $0.engine.reset()
        }
    }

    func setInputMethodComposing(_ isComposing: Bool) {
        state.withLock {
            $0.isInputMethodComposing = isComposing
            $0.engine.reset()
        }
    }

    func reset() {
        state.withLock { $0.engine.reset() }
    }

    // MARK: - Event handling (tap thread)

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS disables taps that stall; turn it back on and start fresh.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            reset()
            return Unmanaged.passUnretained(event)
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            reset()
            return Unmanaged.passUnretained(event)
        case .keyDown:
            break
        default:
            return Unmanaged.passUnretained(event)
        }

        if SyntheticKeyboard.isSynthetic(event) {
            return Unmanaged.passUnretained(event)
        }

        let verdict = state.withLock { state -> Verdict in
            if state.held.isHolding {
                guard let copy = event.copy(), let released = state.held.hold(HeldEvent(event: copy)) else { return .hold }
                state.engine.reset()
                return .release(released)
            }
            // Secure Input (password fields, some terminals) blocks key events
            // anyway; Typio also stops listening rather than work around it.
            guard state.isEnabled, !state.isFrontmostAppExcluded, !state.isInputMethodComposing,
                  !IsSecureEventInputEnabled() else {
                state.engine.reset()
                return .pass
            }

            let decision = state.engine.handle(KeyEventTranslator.input(for: event))
            switch decision {
            case .passThrough:
                return .pass
            case .expandAfterKeystroke(let match):
                let job = job(for: match, delimiter: nil, app: state.frontmostBundleIdentifier)
                state.held.begin(job.claim, swallowed: nil)
                return .expand(job, swallow: false)
            case .expandReplacingDelimiter(let match, let delimiter):
                let job = job(for: match, delimiter: delimiter, app: state.frontmostBundleIdentifier)
                state.held.begin(job.claim, swallowed: event.copy().map { HeldEvent(event: $0) })
                return .expand(job, swallow: true)
            }
        }

        switch verdict {
        case .pass:
            return Unmanaged.passUnretained(event)
        case .hold:
            return nil
        case .release(let events):
            logger.notice("An expansion didn't start in time; let the held keystrokes go")
            replay(events)
            return nil
        case .expand(let job, let swallow):
            injector.perform(job) { [weak self] charactersSaved in
                self?.finishInjection(job.claim)
                if let charactersSaved { self?.onExpansion?(job.snippetID, charactersSaved) }
            }
            return swallow ? nil : Unmanaged.passUnretained(event)
        }
    }

    private func job(for match: ExpansionMatch, delimiter: Delimiter?, app: String?) -> TextInjector.Job {
        TextInjector.Job(
            snippetID: match.entry.id,
            typed: match.typedText,
            text: match.entry.content,
            delimiter: delimiter,
            waitsForKeystroke: delimiter == nil,
            bundleIdentifier: app
        )
    }

    /// Replays anything typed during the insertion, in order, after it.
    private func finishInjection(_ claim: ExpansionClaim) {
        replay(state.withLock { $0.held.finish(claim) })
    }

    private func replay(_ events: [HeldEvent]) {
        for held in events { SyntheticKeyboard.replay(held.event) }
    }
}

/// C callback for the event tap. `userInfo` is the unretained monitor, which
/// outlives the tap because the tap is removed before the monitor goes away.
nonisolated private func keystrokeTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<KeystrokeMonitor>.fromOpaque(userInfo).takeUnretainedValue()
    return monitor.handle(type: type, event: event)
}
