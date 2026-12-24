import Synchronization

/// Who gets to act on an expansion: the injector, which is about to change the
/// text, or the keystroke monitor, which has waited too long for it. Whoever
/// asks first wins, so text is never deleted after its typing was let go.
nonisolated final class ExpansionClaim: Sendable {
    private enum State { case open, committed, abandoned }
    private let state = Mutex(State.open)

    /// The injector calls this before its first change. False means give up.
    func commit() -> Bool {
        state.withLock { state in
            if state == .open { state = .committed }
            return state == .committed
        }
    }

    /// The monitor calls this to take the keystrokes back. False means the
    /// injector is already at work and will finish in a moment.
    func abandon() -> Bool {
        state.withLock { state in
            if state == .open { state = .abandoned }
            return state == .abandoned
        }
    }
}

/// Keystrokes held back while an expansion is being inserted, so they land after it.
///
/// Holding them stops typing in every app, so it can't go on for long. If the
/// insertion hasn't started within `limit` (Typio's main thread or the clipboard
/// is stuck), the next keystroke gives it up and everything held is let go in order.
nonisolated struct HeldKeystrokes<Event> {
    static var limit: Duration { .milliseconds(1500) }

    private var claim: ExpansionClaim?
    private var startedAt = ContinuousClock.now
    private var swallowed: Event?
    private var events: [Event] = []

    var isHolding: Bool { claim != nil }

    /// `swallowed` is the Space, Return or punctuation that set off the expansion. The
    /// injector re-sends it; it's only needed back if the expansion is given up.
    mutating func begin(_ claim: ExpansionClaim, swallowed: Event?, now: ContinuousClock.Instant = .now) {
        self.claim = claim
        self.swallowed = swallowed
        startedAt = now
        events = []
    }

    /// Holds a keystroke. Returns everything to let go now if the expansion was given up.
    mutating func hold(_ event: Event, now: ContinuousClock.Instant = .now) -> [Event]? {
        events.append(event)
        guard let claim, now - startedAt > Self.limit, claim.abandon() else { return nil }
        return release(including: swallowed)
    }

    /// The expansion with `claim` ended. Returns what was typed meanwhile. An expansion
    /// given up earlier may end while a newer one is running; that changes nothing.
    mutating func finish(_ claim: ExpansionClaim) -> [Event] {
        guard self.claim === claim else { return [] }
        return release(including: nil)
    }

    private mutating func release(including first: Event?) -> [Event] {
        defer {
            claim = nil
            swallowed = nil
            events = []
        }
        return (first.map { [$0] } ?? []) + events
    }
}
