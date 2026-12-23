import Foundation
import Testing
@testable import Typio

@Suite("Launch at login")
struct LaunchAtLoginTests {
    private let boot = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aLaunchRightAfterStartupCountsAsLogin() {
        #expect(LaunchAtLogin.isShortlyAfterStartup(bootTime: boot, now: boot.addingTimeInterval(45)))
    }

    @Test func aLaunchLaterInTheDayDoesNot() {
        #expect(!LaunchAtLogin.isShortlyAfterStartup(bootTime: boot, now: boot.addingTimeInterval(LaunchAtLogin.startupWindow + 1)))
        #expect(!LaunchAtLogin.isShortlyAfterStartup(bootTime: boot, now: boot.addingTimeInterval(6 * 3600)))
    }

    @Test func anUnknownOrFutureStartupTimeDoesNot() {
        #expect(!LaunchAtLogin.isShortlyAfterStartup(bootTime: nil, now: boot))
        #expect(!LaunchAtLogin.isShortlyAfterStartup(bootTime: boot.addingTimeInterval(60), now: boot))
    }
}
