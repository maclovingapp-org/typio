#if DEBUG
import AppKit
import TypioCore

/// Development-only remote control for visual and keyboard testing.
///
/// Compiled into Debug builds only, and inactive unless Typio is launched with
/// `-TypioDebugAutomation YES`. Commands arrive as distributed notifications
/// named `app.typio.debug` whose object is the command string, for example:
///
///     key:45:cmd        (⌘N — virtual key code and modifiers)
///     type:Hello        (types text into the focused control)
///     appearance:dark   (light, dark or system)
///
/// Key events are synthesized inside Typio's own process and delivered to the
/// main menu and then the library window, exercising the real menu, focus and
/// responder-chain paths without system-wide event posting, extra permissions,
/// or activating Typio (so it never steals focus from other apps).
extension Notification.Name {
    static let typioDebugVariableOptions = Notification.Name("app.typio.debug.variableOptions")
    static let typioDebugSyncHelp = Notification.Name("app.typio.debug.syncHelp")
}

@MainActor
enum DebugAutomation {
    private static var observer: NSObjectProtocol?
    static weak var model: LibraryModel?
    static weak var coordinator: AppCoordinator?
    static weak var folderSync: FolderSync?
    private static var previousApp: NSRunningApplication?

    static func startIfRequested() {
        guard UserDefaults.standard.bool(forKey: "TypioDebugAutomation"), observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("app.typio.debug"),
            object: nil,
            queue: .main
        ) { notification in
            let command = notification.object as? String ?? ""
            MainActor.assumeIsolated { run(command) }
        }
    }

    private static func run(_ command: String) {
        let parts = command.split(separator: ":", maxSplits: 1).map(String.init)
        guard let verb = parts.first else { return }
        let argument = parts.count > 1 ? parts[1] : ""

        switch verb {
        case "key":
            let fields = argument.split(separator: ":").map(String.init)
            guard let code = fields.first.flatMap(UInt16.init) else { return }
            postKey(code: code, characters: nil, modifiers: modifiers(fields.dropFirst().first ?? ""))
        case "type":
            for character in argument {
                postKey(code: 0, characters: String(character), modifiers: [])
            }
        case "appearance":
            NSApp.appearance = switch argument {
            case "dark": NSAppearance(named: .darkAqua)
            case "light": NSAppearance(named: .aqua)
            default: nil
            }
        case "activate":
            // Remember who was frontmost so "yield" can hand focus straight back.
            let frontmost = NSWorkspace.shared.frontmostApplication
            if frontmost?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                previousApp = frontmost
            }
            NSApp.activate()
        case "cgkey":
            // A CGEvent posted to Typio's own process, which follows the same
            // path as a hardware keystroke (including menu key equivalents).
            let fields = argument.split(separator: ":").map(String.init)
            guard let code = fields.first.flatMap(CGKeyCode.init) else { return }
            var flags: CGEventFlags = []
            let mods = modifiers(fields.dropFirst().first ?? "")
            if mods.contains(.command) { flags.insert(.maskCommand) }
            if mods.contains(.shift) { flags.insert(.maskShift) }
            if mods.contains(.option) { flags.insert(.maskAlternate) }
            if mods.contains(.control) { flags.insert(.maskControl) }
            let pid = ProcessInfo.processInfo.processIdentifier
            for isDown in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: isDown)
                event?.flags = flags
                event?.postToPid(pid)
            }
        case "refresh-menus":
            for item in NSApp.mainMenu?.items ?? [] {
                if let menu = item.submenu { menu.delegate?.menuNeedsUpdate?(menu) }
            }
        case "sidebar":
            // all, favorites, trash, or a group name
            if let item = SidebarItem(rawValue: argument) {
                model?.sidebarSelection = item
            } else if let group = model?.groups().first(where: { $0.name == argument }) {
                model?.sidebarSelection = .group(group.id)
            }
        case "stats-period":
            if let period = StatsPeriod(rawValue: argument) { model?.statsPeriod = period }
        case "edit":
            if let model { model.focusEditor(for: model.snippetSelection) }
        case "resize":
            // resize:<width>x<height>, top-left anchored
            let size = argument.split(separator: "x").compactMap { Double($0) }
            if size.count == 2, let window = targetWindow {
                var frame = window.frame
                frame.origin.y += frame.height - size[1]
                frame.size = CGSize(width: size[0], height: size[1])
                window.setFrame(frame, display: true)
            }
        case "selectAll":
            if let model { model.snippetSelection = Set(model.visibleSnippetIDs.prefix(3)) }
        case "settings":
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        case "inject":
            // inject:<bundle id>|<text> — types as if on the keyboard, for end-to-end
            // expansion tests. Stops the moment another app comes to the front.
            let fields = argument.split(separator: "|", maxSplits: 1).map(String.init)
            guard fields.count == 2 else { return }
            injectTyping(fields[1], into: fields[0])
        case "axvalue":
            // axvalue:<path> — writes the focused text of the frontmost app.
            let value = focusedTextValue() ?? "<unavailable>"
            try? value.write(toFile: argument, atomically: true, encoding: .utf8)
        case "clipboard":
            let value = NSPasteboard.general.string(forType: .string) ?? "<empty>"
            try? value.write(toFile: argument, atomically: true, encoding: .utf8)
        case "showLibrary":
            // As the menu bar's Open Typio does: activates Typio. Pair with "yield".
            let frontmost = NSWorkspace.shared.frontmostApplication
            if frontmost?.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApp = frontmost }
            coordinator?.showLibrary()
        case "syncFolder":
            // syncFolder:<path> connects to a throwaway folder (needs -TypioAllowSampleSync YES).
            if let folderSync {
                SyncMode.current = .folder
                Task { await folderSync.connect(to: URL(filePath: argument)) }
            }
        case "syncHelp":
            // Opens the ? popover on Settings → Data → Folder.
            NotificationCenter.default.post(name: .typioDebugSyncHelp, object: nil)
        case "openLibrary":
            coordinator?.debugOpenLibraryWindow()
        case "onboarding":
            // onboarding:all also shows the first-snippet page.
            coordinator?.showOnboarding(includesFirstSnippet: argument == "all")
        case "onboardingSnapshots":
            // onboardingSnapshots:<directory> writes every welcome page, light and dark.
            coordinator?.writeOnboardingSnapshots(to: URL(filePath: argument, directoryHint: .isDirectory))
        case "browse":
            coordinator?.browser.show()
        case "browseQuery":
            coordinator?.browser.model.query = argument
        case "quickSearch":
            coordinator?.quickSearch.show()
        case "quickQuery":
            coordinator?.quickSearch.model.query = argument
        case "quickDown":
            coordinator?.quickSearch.model.moveSelection(by: 1)
        case "settingsPane":
            UserDefaults.standard.set(argument, forKey: SettingsKey.settingsPane)
        case "newGroup":
            model?.newGroup()
        case "variableOptions":
            // variableOptions:date|time|clipboard opens that popover; "edit" edits the first variable.
            NotificationCenter.default.post(name: .typioDebugVariableOptions, object: argument)
        case "search":
            model?.searchText = argument
        case "select":
            // Selects the snippet with the given shortcut.
            if let model, let id = model.store.snippets(withIDs: model.visibleSnippetIDs).first(where: { $0.shortcut == argument })?.id {
                model.snippetSelection = [id]
            }
        case "yield":
            previousApp?.activate()
            previousApp = nil
        case "dump":
            // Writes focus state to the given path, for checking keyboard behaviour.
            let window = targetWindow
            let report = """
            active: \(NSApp.isActive), frontmost: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")
            keyWindow: \(window?.title ?? "none")
            firstResponder: \(window?.firstResponder.map { String(describing: type(of: $0)) } ?? "none") \((window?.firstResponder as? NSView).map { "x=\(Int($0.convert($0.bounds, to: nil).minX))" } ?? "")
            selection: \(model?.snippetSelection.count ?? -1), resolved: \(model?.selectedSnippets().count ?? -1), visible: \(model?.visibleSnippetIDs.count ?? -1)
            clips:
            \(clipReport(libraryWindow?.contentView?.superview))
            menus:
            \(menuReport(NSApp.mainMenu, depth: 0))
            """
            try? report.write(toFile: argument, atomically: true, encoding: .utf8)
        default:
            break
        }
    }

    /// Every clip view in the window with its scroll offset and size, to catch unexpected scrolling.
    private static func clipReport(_ view: NSView?, depth: Int = 0) -> String {
        guard let view else { return "" }
        var lines: [String] = []
        if let clip = view as? NSClipView {
            let o = clip.bounds.origin
            let f = clip.convert(clip.bounds, to: nil)
            lines.append("clip doc=\(clip.documentView.map { String(describing: type(of: $0)) } ?? "-") origin=(\(Int(o.x)),\(Int(o.y))) frame=(\(Int(f.minX)),\(Int(f.minY)),\(Int(f.width))x\(Int(f.height))) depth=\(depth)")
        }
        if String(describing: type(of: view)).contains("HostingView") {
            let f = view.convert(view.bounds, to: nil)
            lines.append("host \(type(of: view)) frame=(\(Int(f.minX)),\(Int(f.minY)),\(Int(f.width))x\(Int(f.height))) depth=\(depth)")
        }
        for sub in view.subviews { lines.append(clipReport(sub, depth: depth + 1)) }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Posts keystrokes into the HID stream like a keyboard would, so they go
    /// through Typio's own event tap and expansion engine.
    private static func injectTyping(_ text: String, into bundleIdentifier: String) {
        let source = CGEventSource(stateID: .hidSystemState)
        Task { @MainActor in
            for character in text {
                guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleIdentifier else { return }
                let keyCode: CGKeyCode = switch character {
                case " ": 49
                case "\n": 36
                case "\t": 48
                case "\u{8}": 51
                default: 0
                }
                for isDown in [true, false] {
                    guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: isDown) else { continue }
                    event.flags = []
                    if keyCode == 0 {
                        let units = Array(String(character).utf16)
                        event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                    }
                    event.post(tap: .cghidEventTap)
                }
                try? await Task.sleep(for: .milliseconds(35))
            }
        }
    }

    private static func focusedTextValue() -> String? {
        let systemWide = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let element = focused else { return nil }
        var value: CFTypeRef?
        // `focused` is an AXUIElement; CFTypeRef bridging needs the explicit cast.
        guard AXUIElementCopyAttributeValue(element as! AXUIElement, kAXValueAttribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func menuReport(_ menu: NSMenu?, depth: Int) -> String {
        guard let menu, depth < 3 else { return "" }
        menu.update()
        return menu.items.map { item in
            let indent = String(repeating: "  ", count: depth)
            let key = item.keyEquivalent.isEmpty ? "" : " [\(item.keyEquivalentModifierMask.rawValue)+\(item.keyEquivalent)]"
            let line = "\(indent)\(item.isSeparatorItem ? "—" : item.title)\(key)\(item.isEnabled ? "" : " (disabled)")"
            return [line, menuReport(item.submenu, depth: depth + 1)].filter { !$0.isEmpty }.joined(separator: "\n")
        }.joined(separator: "\n")
    }

    private static func modifiers(_ text: String) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        for name in text.split(separator: "+") {
            switch name {
            case "cmd": flags.insert(.command)
            case "shift": flags.insert(.shift)
            case "opt": flags.insert(.option)
            case "ctrl": flags.insert(.control)
            default: break
            }
        }
        return flags
    }

    private static var libraryWindow: NSWindow? {
        NSApp.windows.filter(\.isVisible).max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    private static var targetWindow: NSWindow? {
        NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible && $0.canBecomeKey && !($0 is NSPanel) }
    }

    private static func postKey(code: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags) {
        guard let window = targetWindow else { return }
        if !window.isKeyWindow { window.makeKey() }
        let base = characters ?? character(forKeyCode: code)
        // Real Shift-modified events carry the shifted character, e.g. ⇧⌘N arrives as "N".
        let characters = modifiers.contains(.shift) ? base.uppercased() : base
        let unmodified = characters
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type,
                location: .zero,
                modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                characters: characters,
                charactersIgnoringModifiers: unmodified,
                isARepeat: false,
                keyCode: code
            ) else { continue }
            // The application dispatches key equivalents to the menu bar
            // exactly as it would for a real keystroke.
            NSApp.sendEvent(event)
        }
    }

    /// Characters for the handful of keys the tests need.
    private static func character(forKeyCode code: UInt16) -> String {
        switch code {
        case 45: "n"
        case 2: "d"
        case 3: "f"
        case 36: "\r"
        case 48: "\t"
        case 51: "\u{7F}"
        case 53: "\u{1B}"
        case 125: "\u{F701}"
        case 126: "\u{F700}"
        case 123: "\u{F702}"
        case 124: "\u{F703}"
        case 6: "z"
        case 13: "w"
        case 43: ","
        default: ""
        }
    }
}
#endif
