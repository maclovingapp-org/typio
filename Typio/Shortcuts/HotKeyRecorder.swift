import AppKit
import SwiftUI

/// A field that records a global shortcut by pressing it.
///
/// Click, then press the combination. Esc cancels, Delete clears.
/// Combinations without ⌘, ⌥ or ⌃ are rejected (except function keys),
/// since they'd fire while you type.
struct HotKeyRecorder: View {
    let action: HotKeyAction
    let hotKeys: GlobalHotKeys

    @State private var hotKey: HotKey?
    @State private var isRecording = false
    @State private var liveModifiers: NSEvent.ModifierFlags = []
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: Spacing.xSmall) {
            Button(action: toggleRecording) {
                Text(label)
                    .monospacedDigit()
                    .foregroundStyle(isRecording ? Color.accentColor : (hotKey == nil ? .secondary : .primary))
                    .frame(minWidth: 110)
            }
            .help(isRecording ? "Press a shortcut, or Esc to cancel" : "Click to record a new shortcut")
            .accessibilityLabel(Text("\(action.title) shortcut"))
            .accessibilityValue(Text(hotKey?.displayString ?? String(localized: "None")))

            if hotKey != nil, !isRecording {
                Button("Clear", systemImage: "xmark.circle.fill") { save(nil) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.tertiary)
                    .help("Remove this shortcut")
            }
        }
        .onAppear { hotKey = action.hotKey }
        .onDisappear(perform: stopRecording)
    }

    private var label: String {
        if isRecording {
            return liveModifiers.isEmpty ? String(localized: "Type Shortcut…") : liveModifiers.shortcutSymbols
        }
        return hotKey?.displayString ?? String(localized: "Record Shortcut")
    }

    private func toggleRecording() {
        isRecording ? stopRecording() : startRecording()
    }

    private func startRecording() {
        isRecording = true
        liveModifiers = []
        hotKeys.setSuspended(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            handle(event)
        }
    }

    private func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        hotKeys.setSuspended(false)
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        let modifiers = event.modifierFlags.intersection(HotKey.relevantModifiers)
        if event.type == .flagsChanged {
            liveModifiers = modifiers
            return nil
        }
        switch Int(event.keyCode) {
        case 53 where modifiers.isEmpty: // Esc
            stopRecording()
        case 51 where modifiers.isEmpty, 117 where modifiers.isEmpty: // Delete, Forward Delete
            save(nil)
            stopRecording()
        default:
            let candidate = HotKey(keyCode: Int(event.keyCode), modifiers: modifiers)
            if candidate.isValidGlobalShortcut {
                save(candidate)
                stopRecording()
            } else {
                NSSound.beep()
            }
        }
        return nil
    }

    private func save(_ newValue: HotKey?) {
        hotKey = newValue
        action.hotKey = newValue
        hotKeys.reload()
    }
}
