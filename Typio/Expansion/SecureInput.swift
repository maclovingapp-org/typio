import AppKit
import Carbon.HIToolbox
import CoreGraphics
import SwiftUI

/// macOS Secure Input, which hides every keystroke from Typio.
///
/// An app turns it on while one of its password fields has focus, and some
/// apps (Chrome and other Chromium or Electron apps among them) leave it on
/// after the field is gone, even from the background. While it's on, Typio's
/// keyboard monitor sees nothing, so no shortcut expands anywhere. There's no
/// way around it, so Typio tells the user which app is holding it.
nonisolated enum SecureInput {
    /// The app holding Secure Input, or `nil` when it's off.
    struct Holder: Equatable, Sendable {
        let processIdentifier: pid_t
        /// The app's name, or `nil` if the process has no app (a helper or daemon).
        let appName: String?
    }

    /// Reads the current state. Cheap enough to call every second or two.
    static func current() -> Holder? {
        guard IsSecureEventInputEnabled() else { return nil }
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let pid = (session?["kCGSSessionSecureInputPID"] as? NSNumber)?.int32Value ?? 0
        return holder(processIdentifier: pid, name: { NSRunningApplication(processIdentifier: $0)?.localizedName })
    }

    /// Builds the holder from a process identifier, naming it with `name`.
    /// A zero or unknown identifier still means Secure Input is on.
    static func holder(processIdentifier: pid_t, name: (pid_t) -> String?) -> Holder {
        guard processIdentifier > 0 else { return Holder(processIdentifier: 0, appName: nil) }
        return Holder(processIdentifier: processIdentifier, appName: name(processIdentifier))
    }
}

/// What Typio says while Secure Input is on.
enum SecureInputText {
    static func explanation(for holder: SecureInput.Holder) -> LocalizedStringKey {
        if let name = holder.appName {
            return "\(name) turned it on, so Typio can’t see what you type. Close any password field in \(name), or quit and reopen it."
        }
        return "Another app turned it on, so Typio can’t see what you type. Close any open password field to continue."
    }

    static func menuTitle(for holder: SecureInput.Holder) -> LocalizedStringKey {
        if let name = holder.appName { return "Paused by Secure Input in \(name)" }
        return "Paused by Secure Input"
    }
}
