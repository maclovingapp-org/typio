import Carbon.HIToolbox
import Observation

/// Registers system-wide shortcuts with the Carbon hot key API.
///
/// Unlike an event tap, hot keys need no special permission, work while
/// Typio is in the background, and are delivered only for the exact combos
/// registered: Typio sees nothing else you type through this path.
@MainActor
@Observable
final class GlobalHotKeys {
    /// Actions whose shortcut couldn't be registered, usually because
    /// another app or macOS already owns it.
    private(set) var conflicts: Set<HotKeyAction> = []

    @ObservationIgnored private var registrations: [HotKeyAction: EventHotKeyRef] = [:]
    @ObservationIgnored private var handlers: [HotKeyAction: () -> Void] = [:]
    @ObservationIgnored private var eventHandler: EventHandlerRef?
    @ObservationIgnored private var isSuspended = false

    private static let signature: OSType = 0x5459_504F // "TYPO"

    init() {
        installEventHandler()
    }

    func setHandler(for action: HotKeyAction, _ handler: @escaping () -> Void) {
        handlers[action] = handler
    }

    /// Re-registers every action from its saved shortcut.
    func reload() {
        unregisterAll()
        guard !isSuspended else { return }
        var failed: Set<HotKeyAction> = []
        for action in HotKeyAction.allCases {
            guard let hotKey = action.hotKey else { continue }
            if !register(hotKey, for: action) { failed.insert(action) }
        }
        if failed != conflicts { conflicts = failed }
    }

    /// Stops listening while a shortcut is being recorded, so pressing the
    /// current combo records it instead of triggering it.
    func setSuspended(_ suspended: Bool) {
        isSuspended = suspended
        reload()
    }

    // MARK: - Carbon

    private func register(_ hotKey: HotKey, for action: HotKeyAction) -> Bool {
        let identifier = EventHotKeyID(signature: Self.signature, id: UInt32(HotKeyAction.allCases.firstIndex(of: action) ?? 0))
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(hotKey.keyCode, hotKey.carbonModifiers, identifier, GetApplicationEventTarget(), 0, &reference)
        guard status == noErr, let reference else { return false }
        registrations[action] = reference
        return true
    }

    private func unregisterAll() {
        for reference in registrations.values {
            UnregisterEventHotKey(reference)
        }
        registrations.removeAll()
    }

    private func installEventHandler() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            hotKeyEventHandler,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
    }

    fileprivate func handleHotKey(withID id: UInt32) {
        let actions = HotKeyAction.allCases
        guard Int(id) < actions.count else { return }
        handlers[actions[Int(id)]]?()
    }
}

/// Carbon delivers hot keys on the main thread through the application event target.
nonisolated private func hotKeyEventHandler(
    _ handler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    var identifier = EventHotKeyID()
    let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
        nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier
    )
    guard status == noErr else { return status }
    let id = identifier.id
    let hotKeys = Unmanaged<GlobalHotKeys>.fromOpaque(userData).takeUnretainedValue()
    MainActor.assumeIsolated { hotKeys.handleHotKey(withID: id) }
    return noErr
}
