import Foundation

/// Classification of a pending macOS software update.
public enum UpdateClassification: String, Sendable, Equatable, Hashable {
    /// A major OS upgrade (e.g., macOS Tahoe 26.x).
    case majorOSUpgrade
    /// A Sequoia point release, security update, Safari, Command Line Tools, XProtect, etc.
    case sequoiaOrMinor
}

/// Represents a single pending update discovered from SoftwareUpdate preferences or `softwareupdate -l`.
public struct PendingUpdate: Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let displayName: String
    public let version: String?
    public let identifier: String?
    public let classification: UpdateClassification

    public init(
        id: String? = nil,
        displayName: String,
        version: String? = nil,
        identifier: String? = nil,
        classification: UpdateClassification
    ) {
        self.id = id ?? identifier ?? "\(displayName)-\(version ?? "unknown")"
        self.displayName = displayName
        self.version = version
        self.identifier = identifier
        self.classification = classification
    }
}

/// Aggregated result of evaluating all currently pending updates.
public struct UpdateEvaluation: Sendable, Equatable {
    public let updates: [PendingUpdate]

    public init(updates: [PendingUpdate]) {
        self.updates = updates
    }

    /// Pending updates that belong to macOS Sequoia or minor/security/app updates.
    public var sequoiaOrMinorUpdates: [PendingUpdate] {
        updates.filter { $0.classification == .sequoiaOrMinor }
    }

    /// Pending major OS upgrades (e.g. macOS Tahoe).
    public var majorOSUpgrades: [PendingUpdate] {
        updates.filter { $0.classification == .majorOSUpgrade }
    }

    /// True if any Sequoia or minor update is pending; in this case the badge must NOT be suppressed.
    public var hasSequoiaOrMinorUpdates: Bool {
        !sequoiaOrMinorUpdates.isEmpty
    }

    /// True if only major OS upgrades (or no updates at all) are pending, so badge suppression is permitted.
    public var shouldSuppressBadge: Bool {
        !hasSequoiaOrMinorUpdates
    }
}

/// High-level monitoring state displayed in the Menu Bar UI.
public enum MonitorStatus: Sendable, Equatable {
    case monitoringNoSequoia
    case sequoiaUpdateAvailable([PendingUpdate])
    case paused
    case checking

    public var title: String {
        switch self {
        case .monitoringNoSequoia:
            return "Monitoring (No Sequoia updates)"
        case .sequoiaUpdateAvailable(let updates):
            let count = updates.count
            return count == 1
                ? "Sequoia Update Available (1)"
                : "Sequoia Updates Available (\(count))"
        case .paused:
            return "Paused"
        case .checking:
            return "Checking for updates..."
        }
    }
}
