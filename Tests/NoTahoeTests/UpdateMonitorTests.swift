import Foundation
import Testing
@testable import NoTahoeCore

private final class MockSystemPreferencesManager: SystemPreferencesManaging, @unchecked Sendable {
    var recommendedUpdates: [PendingUpdate] = []
    var cliUpdates: [PendingUpdate] = []
    var badgeCount: Int = 0
    var notificationState = SoftwareUpdateNotificationState(
        userNotificationDate: nil,
        majorOSUserNotificationDate: nil,
        notifiedProductKey: nil
    )

    var badgeSuppressionCalls = 0
    var dockRefreshCalls = 0
    var toastSuppressionCalls: [(referenceDate: Date, majorProductKey: String?)] = []
    var restoreToastCalls = 0

    func readRecommendedUpdates() -> [PendingUpdate] {
        recommendedUpdates
    }

    func fetchSoftwareUpdateCLI() async -> [PendingUpdate] {
        cliUpdates
    }

    func readSoftwareUpdateBadgeCount() -> Int {
        badgeCount
    }

    func readNotificationState() -> SoftwareUpdateNotificationState {
        notificationState
    }

    func suppressSoftwareUpdateBadge() throws {
        badgeSuppressionCalls += 1
        badgeCount = 0
    }

    func suppressSoftwareUpdateToastNags(referenceDate: Date, majorProductKey: String?) throws {
        toastSuppressionCalls.append((referenceDate, majorProductKey))
        let recentDate = referenceDate.addingTimeInterval(-SystemPreferencesManager.recentPastOffset)
        notificationState = SoftwareUpdateNotificationState(
            userNotificationDate: recentDate,
            majorOSUserNotificationDate: recentDate,
            notifiedProductKey: majorProductKey ?? notificationState.notifiedProductKey
        )
    }

    func restoreSoftwareUpdateToastNotifications() throws {
        restoreToastCalls += 1
        notificationState = SoftwareUpdateNotificationState(
            userNotificationDate: nil,
            majorOSUserNotificationDate: notificationState.majorOSUserNotificationDate,
            notifiedProductKey: notificationState.notifiedProductKey
        )
    }

    func refreshSystemSettingsDockTile() {
        dockRefreshCalls += 1
    }
}

private final class ClockBox: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}

@Suite("UpdateMonitor Toast Suppression Tests")
struct UpdateMonitorTests {
    private let tahoeUpdate = PendingUpdate(
        displayName: "macOS Tahoe 26.7.3",
        version: "26.7.3",
        identifier: "MSU_UPDATE_25G342_full_26.7.3_major",
        classification: .majorOSUpgrade
    )

    private let sequoiaUpdate = PendingUpdate(
        displayName: "macOS Sequoia 15.8.4",
        version: "15.8.4",
        identifier: "MSU_UPDATE_24H300_patch_15.8.4_minor",
        classification: .sequoiaOrMinor
    )

    private func makeIsolatedDefaults() -> UserDefaults {
        let suiteName = "com.bomshankamachines.NoTahoe.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    @Test("Suppresses Tahoe toast nags even when Dock badge is zero and replaces future dates")
    @MainActor
    func suppressesToastWhenBadgeIsZeroAndFutureDatePresent() async {
        let mock = MockSystemPreferencesManager()
        mock.recommendedUpdates = [tahoeUpdate]
        mock.badgeCount = 0

        let start = Date(timeIntervalSince1970: 1_795_350_000)
        // Simulate legacy 2035-01-01 date that Sequoia's SoftwareUpdateNotificationManager rejects.
        mock.notificationState = SoftwareUpdateNotificationState(
            userNotificationDate: start.addingTimeInterval(60 * 60 * 24 * 365 * 8),
            majorOSUserNotificationDate: start.addingTimeInterval(60 * 60 * 24 * 365 * 8),
            notifiedProductKey: nil
        )

        let clock = ClockBox(start)
        let monitor = UpdateMonitor(
            preferencesManager: mock,
            defaults: makeIsolatedDefaults(),
            nowProvider: { clock.now }
        )

        await monitor.evaluateAndSuppressIfNeeded(forceCLIRefresh: true)

        #expect(mock.badgeSuppressionCalls == 0)
        #expect(mock.toastSuppressionCalls.count == 1)
        #expect(mock.toastSuppressionCalls[0].majorProductKey == "MSU_UPDATE_25G342_full_26.7.3_major")
        #expect(mock.notificationState.userNotificationDate == start.addingTimeInterval(-60))
        #expect(mock.notificationState.majorOSUserNotificationDate == start.addingTimeInterval(-60))

        // Immediate follow-up tick (e.g. from PlistWatcher) must NOT write again.
        clock.now = start.addingTimeInterval(1)
        await monitor.evaluateAndSuppressIfNeeded(forceCLIRefresh: false)
        #expect(mock.toastSuppressionCalls.count == 1)

        // After toastRefreshInterval (1 hour), it should refresh once.
        clock.now = start.addingTimeInterval(UpdateMonitor.toastRefreshInterval)
        await monitor.evaluateAndSuppressIfNeeded(forceCLIRefresh: false)
        #expect(mock.toastSuppressionCalls.count == 2)
    }

    @Test("Refreshes toast suppression when a newer Tahoe product key appears")
    @MainActor
    func refreshesWhenNewTahoeProductKeyAppears() async {
        let mock = MockSystemPreferencesManager()
        mock.recommendedUpdates = [tahoeUpdate]

        let start = Date(timeIntervalSince1970: 1_795_350_000)
        let clock = ClockBox(start)
        let monitor = UpdateMonitor(
            preferencesManager: mock,
            defaults: makeIsolatedDefaults(),
            nowProvider: { clock.now }
        )

        await monitor.evaluateAndSuppressIfNeeded(forceCLIRefresh: true)
        #expect(mock.toastSuppressionCalls.count == 1)

        // 5 minutes later, Apple ships Tahoe 26.7.4
        clock.now = start.addingTimeInterval(300)
        mock.recommendedUpdates = [
            PendingUpdate(
                displayName: "macOS Tahoe 26.7.4",
                version: "26.7.4",
                identifier: "MSU_UPDATE_25G400_full_26.7.4_major",
                classification: .majorOSUpgrade
            )
        ]

        await monitor.evaluateAndSuppressIfNeeded(forceCLIRefresh: false)
        #expect(mock.toastSuppressionCalls.count == 2)
        #expect(mock.notificationState.notifiedProductKey == "MSU_UPDATE_25G400_full_26.7.4_major")
    }

    @Test("Restores toast notifications once when a real Sequoia update becomes available")
    @MainActor
    func restoresToastNotificationsForSequoiaUpdate() async {
        let mock = MockSystemPreferencesManager()
        mock.recommendedUpdates = [tahoeUpdate]

        let start = Date(timeIntervalSince1970: 1_795_350_000)
        let clock = ClockBox(start)
        let monitor = UpdateMonitor(
            preferencesManager: mock,
            defaults: makeIsolatedDefaults(),
            nowProvider: { clock.now }
        )

        await monitor.evaluateAndSuppressIfNeeded(forceCLIRefresh: true)
        #expect(mock.toastSuppressionCalls.count == 1)
        #expect(mock.restoreToastCalls == 0)

        // Now a Sequoia update appears alongside Tahoe
        clock.now = start.addingTimeInterval(120)
        mock.recommendedUpdates = [tahoeUpdate, sequoiaUpdate]
        mock.badgeCount = 1

        await monitor.evaluateAndSuppressIfNeeded(forceCLIRefresh: false)
        #expect(mock.badgeSuppressionCalls == 0)
        #expect(mock.restoreToastCalls == 1)
        #expect(mock.notificationState.userNotificationDate == nil)

        // Subsequent ticks while Sequoia update remains pending should not repeatedly write
        clock.now = start.addingTimeInterval(180)
        await monitor.evaluateAndSuppressIfNeeded(forceCLIRefresh: false)
        #expect(mock.restoreToastCalls == 1)
    }
}
