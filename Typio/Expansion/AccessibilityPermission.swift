import AppKit
import ApplicationServices
import Observation

/// Tracks whether Typio is allowed to use Accessibility, which it needs to
/// notice shortcuts and replace them.
///
/// macOS broadcasts a notification when the Accessibility list changes, so
/// the status updates as soon as the user flips the switch. A backstop check
/// runs only while access is missing and stops once granted: every 1.5 s for
/// two minutes after Typio sends the user to System Settings, then every 15 s,
/// so a Mac that never grants access isn't woken constantly.
@MainActor
@Observable
final class AccessibilityPermission {
    private(set) var isGranted = AXIsProcessTrusted()

    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var pollTask: Task<Void, Never>?

    func startMonitoring() {
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // The trust database updates just after the notification arrives.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                self?.refresh()
            }
        }
        refresh()
    }

    func refresh() {
        let granted = AXIsProcessTrusted()
        if granted != isGranted { isGranted = granted }
        granted ? stopPolling() : startPolling()
    }

    /// Opens System Settings at Privacy & Security → Accessibility.
    func openSystemSettings() {
        // Registers Typio in the list so the user only has to flip its switch.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": false] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        lastRequest = .now
        startPolling()
    }

    @ObservationIgnored private var lastRequest = ContinuousClock.now

    private func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                let isWaiting = self.map { ContinuousClock.now - $0.lastRequest < .seconds(120) } ?? false
                try? await Task.sleep(for: isWaiting ? .seconds(1.5) : .seconds(15))
                guard let self else { return }
                if AXIsProcessTrusted() {
                    self.refresh()
                    return
                }
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }
}
