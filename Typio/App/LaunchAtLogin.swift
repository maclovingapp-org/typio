import AppKit
import OSLog
import ServiceManagement

/// Typio's login item, managed through `SMAppService`.
@MainActor
enum LaunchAtLogin {
    private static let logger = Logger(subsystem: "app.typio.Typio", category: "LaunchAtLogin")

    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// macOS asked the user to approve the login item in System Settings.
    static var needsApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    /// Returns whether the change took effect.
    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return true
        } catch {
            logger.error("Couldn't change the login item: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    static func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    /// How soon after the Mac starts a launch still counts as part of logging in.
    nonisolated static let startupWindow: TimeInterval = 180

    /// Whether this launch came from logging in rather than the user. Read it while
    /// launching finishes: the Apple event it checks is only available then.
    ///
    /// macOS marks login item launches with an Apple event, but not every launch at
    /// login carries it (apps reopened after a restart don't), so a launch in the first
    /// minutes after the Mac starts counts too.
    static var isLaunchingAtLogin: Bool {
        isLoginItemLaunch || isShortlyAfterStartup(bootTime: bootTime, now: .now)
    }

    private static var isLoginItemLaunch: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    nonisolated static func isShortlyAfterStartup(bootTime: Date?, now: Date) -> Bool {
        guard let bootTime else { return false }
        let elapsed = now.timeIntervalSince(bootTime)
        return elapsed >= 0 && elapsed < startupWindow
    }

    /// When the Mac started, in wall-clock time, so time asleep counts.
    private static var bootTime: Date? {
        var time = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &time, &size, nil, 0) == 0, time.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(time.tv_sec) + TimeInterval(time.tv_usec) / 1_000_000)
    }
}
