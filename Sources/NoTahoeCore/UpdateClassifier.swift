import Foundation

/// Pure parsing and classification logic for pending macOS updates.
public enum UpdateClassifier: Sendable {
    /// Classifies a single update as either a major OS upgrade (e.g. macOS Tahoe)
    /// or a Sequoia / minor / security / tool update.
    public static func classify(
        displayName: String,
        version: String?,
        identifier: String?
    ) -> UpdateClassification {
        let lowerName = displayName.lowercased()
        let lowerId = (identifier ?? "").lowercased()

        // Explicit major-upgrade markers in MSU identifier or product name.
        if lowerId.hasSuffix("_major") || lowerId.contains("_major_") {
            return .majorOSUpgrade
        }

        if lowerName.contains("tahoe") {
            return .majorOSUpgrade
        }

        // If it's a macOS OS update (not an app like Safari or Command Line Tools),
        // check whether the major version is >= 16 (Sequoia is 15.x; Tahoe is 26.x).
        let isMacOSUpdate = lowerName.contains("macos ") || lowerId.hasPrefix("msu_update_")
        if isMacOSUpdate {
            if let major = extractMajorVersion(from: version) ?? extractMajorVersionFromName(displayName) {
                if major >= 16 {
                    return .majorOSUpgrade
                }
            }
        }

        return .sequoiaOrMinor
    }

    /// Parses the `RecommendedUpdates` array from `/Library/Preferences/com.apple.SoftwareUpdate.plist`.
    public static func parseRecommendedUpdates(_ rawUpdates: [[String: Any]]) -> [PendingUpdate] {
        rawUpdates.compactMap { entry in
            let displayName = (entry["Display Name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let identifier = (entry["Identifier"] as? String) ?? (entry["Product Key"] as? String)
            let version = (entry["Display Version"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

            guard let name = displayName, !name.isEmpty else {
                // Fall back to identifier if Display Name is missing.
                guard let fallbackId = identifier, !fallbackId.isEmpty else {
                    return nil
                }
                let classification = classify(displayName: fallbackId, version: version, identifier: fallbackId)
                return PendingUpdate(
                    id: fallbackId,
                    displayName: fallbackId,
                    version: version,
                    identifier: fallbackId,
                    classification: classification
                )
            }

            let classification = classify(displayName: name, version: version, identifier: identifier)
            return PendingUpdate(
                id: identifier ?? "\(name)-\(version ?? "unknown")",
                displayName: name,
                version: version,
                identifier: identifier,
                classification: classification
            )
        }
    }

    /// Parses the stdout of `/usr/sbin/softwareupdate -l`.
    public static func parseSoftwareUpdateOutput(_ output: String) -> [PendingUpdate] {
        let lines = output.components(separatedBy: .newlines)
        var results: [PendingUpdate] = []
        var currentLabel: String?

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            if line.hasPrefix("* Label:") {
                let label = line.dropFirst("* Label:".count).trimmingCharacters(in: .whitespacesAndNewlines)
                currentLabel = label
                continue
            }

            if line.hasPrefix("* ") {
                // Legacy format: `* <label>` without `Label:` prefix.
                let label = line.dropFirst(2).trimmingCharacters(in: .whitespacesAndNewlines)
                currentLabel = label
                continue
            }

            if line.hasPrefix("Title:"), let parsed = parseTitleLine(line, label: currentLabel) {
                results.append(parsed)
                currentLabel = nil
            }
        }

        // If a `* Label:` had no following `Title:` line, emit it using the label itself.
        if let danglingLabel = currentLabel, !danglingLabel.isEmpty {
            let classification = classify(displayName: danglingLabel, version: nil, identifier: danglingLabel)
            results.append(
                PendingUpdate(
                    id: danglingLabel,
                    displayName: danglingLabel,
                    version: nil,
                    identifier: danglingLabel,
                    classification: classification
                )
            )
        }

        return results
    }

    /// Combines updates from `RecommendedUpdates` and `softwareupdate -l`, deduplicating equivalent entries.
    public static func evaluate(
        recommendedUpdates: [PendingUpdate],
        cliUpdates: [PendingUpdate]
    ) -> UpdateEvaluation {
        var merged: [PendingUpdate] = []
        var seenKeys = Set<String>()

        for update in recommendedUpdates + cliUpdates {
            let key = "\(update.displayName.lowercased())|\(update.version ?? "")"
            if seenKeys.insert(key).inserted {
                merged.append(update)
            }
        }

        return UpdateEvaluation(updates: merged)
    }

    // MARK: - Private Helpers

    private static func parseTitleLine(_ line: String, label: String?) -> PendingUpdate? {
        // Format: `Title: macOS Tahoe 26.7.3, Version: 26.7.3, Size: 14567890K, Recommended: YES, Action: restart,`
        var title: String?
        var version: String?

        let parts = line.components(separatedBy: ",")
        for part in parts {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("Title:") {
                title = trimmed.dropFirst("Title:".count).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if trimmed.hasPrefix("Version:") {
                version = trimmed.dropFirst("Version:".count).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        guard let resolvedTitle = title, !resolvedTitle.isEmpty else {
            return nil
        }

        let classification = classify(displayName: resolvedTitle, version: version, identifier: label)
        return PendingUpdate(
            id: label ?? "\(resolvedTitle)-\(version ?? "unknown")",
            displayName: resolvedTitle,
            version: version,
            identifier: label,
            classification: classification
        )
    }

    private static func extractMajorVersion(from version: String?) -> Int? {
        guard let version = version?.trimmingCharacters(in: .whitespacesAndNewlines),
              !version.isEmpty else {
            return nil
        }
        let firstComponent = version.split(separator: ".").first ?? ""
        return Int(firstComponent)
    }

    private static func extractMajorVersionFromName(_ name: String) -> Int? {
        // Match standalone version numbers like "26.7.3" or "15.7.2" in display names.
        for token in name.split(separator: " ") {
            if token.contains("."), let major = extractMajorVersion(from: String(token)) {
                return major
            }
        }
        return nil
    }
}
