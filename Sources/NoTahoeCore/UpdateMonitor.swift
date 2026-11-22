import AppKit
import Foundation
import Observation
import ServiceManagement

@MainActor
@Observable
public final class UpdateMonitor {
    public private(set) var status: MonitorStatus = .monitoringNoSequoia
    public private(set) var isPaused: Bool = false
    public private(set) var isChecking: Bool = false
    public private(set) var pendingSequoiaUpdates: [PendingUpdate] = []
    public private(set) var pendingMajorUpgrades: [PendingUpdate] = []
    public private(set) var lastSuppressedDate: Date?
    public private(set) var suppressedCount: Int = 0
    public private(set) var lastCheckedDate: Date?
    public private(set) var launchAtLogin: Bool = false
    public private(set) var lastError: String?

    private let preferencesManager: any SystemPreferencesManaging
    private let defaults: UserDefaults
    private let nowProvider: @Sendable () -> Date
    private var watcher: PlistWatcher?
    private var cachedCLIUpdates: [PendingUpdate] = []
    private var lastCLICheckDate: Date?
    private var hasStarted = false
    private var didPinToastSuppression = false

    private static let suppressedCountKey = "NoTahoe.SuppressedCount"
    private static let lastSuppressedDateKey = "NoTahoe.LastSuppressedDate"
    private static let cliRefreshInterval: TimeInterval = 15 * 60
    public static let toastRefreshInterval: TimeInterval = 60 * 60

    public init(
        preferencesManager: any SystemPreferencesManaging = SystemPreferencesManager(),
        defaults: UserDefaults = .standard,
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.preferencesManager = preferencesManager
        self.defaults = defaults
        self.nowProvider = nowProvider
        self.suppressedCount = defaults.integer(forKey: Self.suppressedCountKey)
        self.lastSuppressedDate = defaults.object(forKey: Self.lastSuppressedDateKey) as? Date
        self.launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    public func start() {
        guard !hasStarted else { return }
        hasStarted = true

        let watcher = PlistWatcher(fallbackInterval: 60) { [weak self] in
            Task { @MainActor [weak self] in
                await self?.handleWatcherTick()
            }
        }
        self.watcher = watcher
        watcher.start()

        Task {
            await evaluateAndSuppressIfNeeded(forceCLIRefresh: true)
        }
    }

    public func togglePause() {
        isPaused.toggle()
        if isPaused {
            status = .paused
        } else {
            Task {
                await evaluateAndSuppressIfNeeded(forceCLIRefresh: true)
            }
        }
    }

    public func checkNow() {
        Task {
            await evaluateAndSuppressIfNeeded(forceCLIRefresh: true)
        }
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        lastError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = SMAppService.mainApp.status == .enabled
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            lastError = "Launch at Login failed: \(error.localizedDescription)"
        }
    }

    public func quit() {
        watcher?.stop()
        NSApplication.shared.terminate(nil)
    }

    // MARK: - Evaluation

    private func handleWatcherTick() async {
        guard !isPaused else { return }
        let needsCLIRefresh: Bool
        if let lastCLICheckDate {
            needsCLIRefresh = Date().timeIntervalSince(lastCLICheckDate) >= Self.cliRefreshInterval
        } else {
            needsCLIRefresh = true
        }
        await evaluateAndSuppressIfNeeded(forceCLIRefresh: needsCLIRefresh)
    }

    public func evaluateAndSuppressIfNeeded(forceCLIRefresh: Bool) async {
        guard !isPaused else {
            status = .paused
            return
        }
        guard !isChecking else { return }

        isChecking = true
        lastError = nil
        if forceCLIRefresh {
            status = .checking
        }

        defer {
            isChecking = false
        }

        let recommended = preferencesManager.readRecommendedUpdates()

        let now = nowProvider()

        if forceCLIRefresh {
            cachedCLIUpdates = await preferencesManager.fetchSoftwareUpdateCLI()
            lastCLICheckDate = now
        }

        let evaluation = UpdateClassifier.evaluate(
            recommendedUpdates: recommended,
            cliUpdates: cachedCLIUpdates
        )

        pendingSequoiaUpdates = evaluation.sequoiaOrMinorUpdates
        pendingMajorUpgrades = evaluation.majorOSUpgrades
        lastCheckedDate = now

        if evaluation.hasSequoiaOrMinorUpdates {
            status = .sequoiaUpdateAvailable(evaluation.sequoiaOrMinorUpdates)
            // Leave the System Settings badge intact and restore toast notifications
            // so the user sees the real Sequoia update.
            if didPinToastSuppression {
                do {
                    try preferencesManager.restoreSoftwareUpdateToastNotifications()
                    didPinToastSuppression = false
                } catch {
                    lastError = error.localizedDescription
                }
            }
            return
        }

        status = .monitoringNoSequoia

        let currentBadge = preferencesManager.readSoftwareUpdateBadgeCount()
        if currentBadge > 0 {
            do {
                try preferencesManager.suppressSoftwareUpdateBadge()
                preferencesManager.refreshSystemSettingsDockTile()

                suppressedCount += 1
                lastSuppressedDate = now
                defaults.set(suppressedCount, forKey: Self.suppressedCountKey)
                defaults.set(now, forKey: Self.lastSuppressedDateKey)
            } catch {
                lastError = error.localizedDescription
            }
        }

        // Independently of the Dock badge, keep SoftwareUpdateNotificationManager's
        // throttle timestamps in the recent past so Tahoe toast banners are suppressed.
        let majorProductKey = evaluation.majorOSUpgrades
            .compactMap(\.identifier)
            .first { !$0.isEmpty }
        let notificationState = preferencesManager.readNotificationState()

        if Self.needsToastSuppressionRefresh(
            state: notificationState,
            now: now,
            majorProductKey: majorProductKey
        ) {
            do {
                try preferencesManager.suppressSoftwareUpdateToastNags(
                    referenceDate: now,
                    majorProductKey: majorProductKey
                )
                didPinToastSuppression = true
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    /// Returns true if `com.apple.SoftwareUpdate` notification throttle keys should be refreshed.
    public static func needsToastSuppressionRefresh(
        state: SoftwareUpdateNotificationState,
        now: Date,
        majorProductKey: String?
    ) -> Bool {
        if !isRecentPastDate(state.userNotificationDate, now: now) {
            return true
        }
        if !isRecentPastDate(state.majorOSUserNotificationDate, now: now) {
            return true
        }
        if let majorProductKey, !majorProductKey.isEmpty, state.notifiedProductKey != majorProductKey {
            return true
        }
        return false
    }

    private static func isRecentPastDate(_ date: Date?, now: Date) -> Bool {
        guard let date else { return false }
        // Future dates are rejected by Sequoia's SoftwareUpdateNotificationManager.
        if date > now {
            return false
        }
        return now.timeIntervalSince(date) < toastRefreshInterval
    }
}
