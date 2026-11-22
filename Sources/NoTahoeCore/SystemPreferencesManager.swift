import Foundation

/// Snapshot of user-level Software Update notification throttling preferences.
public struct SoftwareUpdateNotificationState: Sendable, Equatable {
    public let userNotificationDate: Date?
    public let majorOSUserNotificationDate: Date?
    public let notifiedProductKey: String?

    public init(
        userNotificationDate: Date?,
        majorOSUserNotificationDate: Date?,
        notifiedProductKey: String?
    ) {
        self.userNotificationDate = userNotificationDate
        self.majorOSUserNotificationDate = majorOSUserNotificationDate
        self.notifiedProductKey = notifiedProductKey
    }
}

/// Abstraction over macOS preference reads/writes and Dock tile refresh for testability.
public protocol SystemPreferencesManaging: Sendable {
    func readRecommendedUpdates() -> [PendingUpdate]
    func fetchSoftwareUpdateCLI() async -> [PendingUpdate]
    func readSoftwareUpdateBadgeCount() -> Int
    func readNotificationState() -> SoftwareUpdateNotificationState
    func suppressSoftwareUpdateBadge() throws
    func suppressSoftwareUpdateToastNags(referenceDate: Date, majorProductKey: String?) throws
    func restoreSoftwareUpdateToastNotifications() throws
    func refreshSystemSettingsDockTile()
}

public enum SystemPreferencesError: LocalizedError, Sendable {
    case preferenceSyncFailed(domain: String)

    public var errorDescription: String? {
        switch self {
        case .preferenceSyncFailed(let domain):
            return "Failed to synchronize preferences for \(domain)."
        }
    }
}

public struct SystemPreferencesManager: SystemPreferencesManaging {
    private static let systemPreferencesDomain = "com.apple.systempreferences"
    private static let softwareUpdateDomain = "com.apple.SoftwareUpdate"
    private static let attentionKey = "AttentionPrefBundleIDs"
    private static let softwareUpdateAttentionBundleIDs = [
        "com.apple.preferences.softwareupdate",
        "com.apple.Software-Update-Settings.extension",
        "com.apple.FollowUpSettings.FollowUpSettingsExtension"
    ]
    private static let systemSoftwareUpdatePlistPath = "/Library/Preferences/com.apple.SoftwareUpdate.plist"
    private static let userNotificationDateKey = "UserNotificationDate"
    private static let majorOSUserNotificationDateKey = "MajorOSUserNotificationDate"
    private static let availableUpdatesNotificationProductKey = "AvailableUpdatesNotificationProductKey"

    /// Offset into the recent past (60 seconds) used when pinning notification dates.
    /// Sequoia's `SoftwareUpdateNotificationManager` explicitly rejects future dates
    /// (`lastDate > now` immediately fires a toast), whereas a recent past date keeps
    /// `lastDate <= now < lastDate + interval`.
    public static let recentPastOffset: TimeInterval = 60

    public init() {}

    public func readRecommendedUpdates() -> [PendingUpdate] {
        let url = URL(fileURLWithPath: Self.systemSoftwareUpdatePlistPath)
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let recommended = plist["RecommendedUpdates"] as? [[String: Any]] else {
            return []
        }
        return UpdateClassifier.parseRecommendedUpdates(recommended)
    }

    public func fetchSoftwareUpdateCLI() async -> [PendingUpdate] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/softwareupdate")
                process.arguments = ["-l"]

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: [])
                    return
                }

                // Enforce a 30-second timeout so a slow catalog lookup never stalls the monitor.
                let timeoutWorkItem = DispatchWorkItem {
                    if process.isRunning {
                        process.terminate()
                    }
                }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 30, execute: timeoutWorkItem)

                let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                timeoutWorkItem.cancel()

                let output = String(data: data, encoding: .utf8) ?? ""
                let parsed = UpdateClassifier.parseSoftwareUpdateOutput(output)
                continuation.resume(returning: parsed)
            }
        }
    }

    public func readSoftwareUpdateBadgeCount() -> Int {
        let domain = Self.systemPreferencesDomain as CFString
        let key = Self.attentionKey as CFString
        CFPreferencesAppSynchronize(domain)
        guard let rawValue = CFPreferencesCopyAppValue(key, domain),
              let dict = rawValue as? [String: Any] else {
            return 0
        }

        var total = 0
        for bundleID in Self.softwareUpdateAttentionBundleIDs {
            if let intValue = dict[bundleID] as? Int {
                total += max(0, intValue)
            } else if let numberValue = dict[bundleID] as? NSNumber {
                total += max(0, numberValue.intValue)
            }
        }
        return total
    }

    public func readNotificationState() -> SoftwareUpdateNotificationState {
        let swUpdateDomain = Self.softwareUpdateDomain as CFString
        CFPreferencesAppSynchronize(swUpdateDomain)

        let userDate = CFPreferencesCopyAppValue(Self.userNotificationDateKey as CFString, swUpdateDomain) as? Date
        let majorDate = CFPreferencesCopyAppValue(Self.majorOSUserNotificationDateKey as CFString, swUpdateDomain) as? Date
        let productKey = CFPreferencesCopyAppValue(Self.availableUpdatesNotificationProductKey as CFString, swUpdateDomain) as? String

        return SoftwareUpdateNotificationState(
            userNotificationDate: userDate,
            majorOSUserNotificationDate: majorDate,
            notifiedProductKey: productKey
        )
    }

    public func suppressSoftwareUpdateBadge() throws {
        // Clear Software Update / FollowUp badge counts in AttentionPrefBundleIDs
        let sysPrefsDomain = Self.systemPreferencesDomain as CFString
        let attentionKey = Self.attentionKey as CFString
        CFPreferencesAppSynchronize(sysPrefsDomain)
        var attentionDict = (CFPreferencesCopyAppValue(attentionKey, sysPrefsDomain) as? [String: Any]) ?? [:]
        for bundleID in Self.softwareUpdateAttentionBundleIDs {
            if attentionDict[bundleID] != nil || bundleID == "com.apple.preferences.softwareupdate" {
                attentionDict[bundleID] = 0
            }
        }
        CFPreferencesSetAppValue(attentionKey, attentionDict as CFDictionary, sysPrefsDomain)

        if !CFPreferencesAppSynchronize(sysPrefsDomain) {
            throw SystemPreferencesError.preferenceSyncFailed(domain: Self.systemPreferencesDomain)
        }
    }

    public func suppressSoftwareUpdateToastNags(referenceDate: Date, majorProductKey: String?) throws {
        // Pin UserNotificationDate and MajorOSUserNotificationDate to the recent past (now - 60s)
        // so SoftwareUpdateNotificationManager sees `lastDate <= now` and `now < lastDate + interval`.
        let swUpdateDomain = Self.softwareUpdateDomain as CFString
        let recentDate = referenceDate.addingTimeInterval(-Self.recentPastOffset) as CFDate
        CFPreferencesSetAppValue(Self.userNotificationDateKey as CFString, recentDate, swUpdateDomain)
        CFPreferencesSetAppValue(Self.majorOSUserNotificationDateKey as CFString, recentDate, swUpdateDomain)

        if let majorProductKey, !majorProductKey.isEmpty {
            CFPreferencesSetAppValue(
                Self.availableUpdatesNotificationProductKey as CFString,
                majorProductKey as CFString,
                swUpdateDomain
            )
        }

        if !CFPreferencesAppSynchronize(swUpdateDomain) {
            throw SystemPreferencesError.preferenceSyncFailed(domain: Self.softwareUpdateDomain)
        }
    }

    public func restoreSoftwareUpdateToastNotifications() throws {
        // Clear UserNotificationDate so macOS can immediately notify about real Sequoia updates.
        let swUpdateDomain = Self.softwareUpdateDomain as CFString
        CFPreferencesSetAppValue(Self.userNotificationDateKey as CFString, nil, swUpdateDomain)

        if !CFPreferencesAppSynchronize(swUpdateDomain) {
            throw SystemPreferencesError.preferenceSyncFailed(domain: Self.softwareUpdateDomain)
        }
    }

    private static let refreshDockTileNotification = Notification.Name("com.apple.systempreferences.refreshdocktile")

    public func refreshSystemSettingsDockTile() {
        DistributedNotificationCenter.default().postNotificationName(
            Self.refreshDockTileNotification,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }
}
