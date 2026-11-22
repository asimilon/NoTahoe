import Testing
@testable import NoTahoeCore

@Suite("UpdateClassifier Tests")
struct UpdateClassifierTests {
    @Test("Classifies macOS Tahoe 26.x from RecommendedUpdates as major OS upgrade")
    func recommendedTahoeOnly() {
        let rawRecommended: [[String: Any]] = [
            [
                "Display Name": "macOS Tahoe 26.7.3",
                "Display Version": "26.7.3",
                "Identifier": "MSU_UPDATE_25G342_full_26.7.3_major",
                "MobileSoftwareUpdate": 1,
                "Product Key": "MSU_UPDATE_25G342_full_26.7.3_major"
            ]
        ]

        let updates = UpdateClassifier.parseRecommendedUpdates(rawRecommended)
        #expect(updates.count == 1)
        #expect(updates[0].classification == .majorOSUpgrade)
        #expect(updates[0].displayName == "macOS Tahoe 26.7.3")
        #expect(updates[0].version == "26.7.3")

        let evaluation = UpdateClassifier.evaluate(recommendedUpdates: updates, cliUpdates: [])
        #expect(evaluation.hasSequoiaOrMinorUpdates == false)
        #expect(evaluation.shouldSuppressBadge == true)
        #expect(evaluation.majorOSUpgrades.count == 1)
    }

    @Test("Classifies Sequoia point release as sequoiaOrMinor and preserves badge")
    func sequoiaPointRelease() {
        let rawRecommended: [[String: Any]] = [
            [
                "Display Name": "macOS Sequoia 15.7.2",
                "Display Version": "15.7.2",
                "Identifier": "MSU_UPDATE_24G200_patch_15.7.2_minor",
                "Product Key": "MSU_UPDATE_24G200_patch_15.7.2_minor"
            ]
        ]

        let updates = UpdateClassifier.parseRecommendedUpdates(rawRecommended)
        #expect(updates.count == 1)
        #expect(updates[0].classification == .sequoiaOrMinor)

        let evaluation = UpdateClassifier.evaluate(recommendedUpdates: updates, cliUpdates: [])
        #expect(evaluation.hasSequoiaOrMinorUpdates == true)
        #expect(evaluation.shouldSuppressBadge == false)
        #expect(evaluation.sequoiaOrMinorUpdates.count == 1)
    }

    @Test("Mixed Tahoe and Safari/CLT/Sequoia updates do not suppress badge")
    func mixedUpdatesPreserveBadge() {
        let rawRecommended: [[String: Any]] = [
            [
                "Display Name": "macOS Tahoe 26.7.3",
                "Display Version": "26.7.3",
                "Identifier": "MSU_UPDATE_25G342_full_26.7.3_major"
            ],
            [
                "Display Name": "Safari 18.4",
                "Display Version": "18.4",
                "Identifier": "Safari18.4SequoiaAuto-18.4"
            ]
        ]

        let cliOutput = """
        Software Update Tool

        Finding available software
        Software Update found the following new or updated software:
        * Label: Command Line Tools for Xcode-16.2
        \tTitle: Command Line Tools for Xcode, Version: 16.2, Size: 750000K, Recommended: YES,
        * Label: macOS Tahoe 26.7.3-26.7.3
        \tTitle: macOS Tahoe 26.7.3, Version: 26.7.3, Size: 14567890K, Recommended: YES, Action: restart,
        """

        let recommended = UpdateClassifier.parseRecommendedUpdates(rawRecommended)
        let cli = UpdateClassifier.parseSoftwareUpdateOutput(cliOutput)
        let evaluation = UpdateClassifier.evaluate(recommendedUpdates: recommended, cliUpdates: cli)

        #expect(evaluation.hasSequoiaOrMinorUpdates == true)
        #expect(evaluation.shouldSuppressBadge == false)
        // Tahoe should be deduplicated across RecommendedUpdates and CLI
        #expect(evaluation.majorOSUpgrades.count == 1)
        #expect(evaluation.sequoiaOrMinorUpdates.count == 2)
    }

    @Test("Parses empty softwareupdate -l output cleanly")
    func emptySoftwareUpdateOutput() {
        let output = """
        Software Update Tool

        Finding available software
        No new software available.
        """

        let parsed = UpdateClassifier.parseSoftwareUpdateOutput(output)
        #expect(parsed.isEmpty)

        let evaluation = UpdateClassifier.evaluate(recommendedUpdates: [], cliUpdates: parsed)
        #expect(evaluation.shouldSuppressBadge == true)
        #expect(evaluation.updates.isEmpty)
    }

    @Test("Classifies Rapid Security Response and XProtect as sequoiaOrMinor")
    func securityAndXProtectUpdates() {
        let rsr = UpdateClassifier.classify(
            displayName: "macOS Rapid Security Response 15.7.2 (a)",
            version: "15.7.2 (a)",
            identifier: "RSR_15.7.2_a"
        )
        let xprotect = UpdateClassifier.classify(
            displayName: "XProtectPlistConfigData",
            version: "5288",
            identifier: "XProtectPlistConfigData_10_15-5288"
        )

        #expect(rsr == .sequoiaOrMinor)
        #expect(xprotect == .sequoiaOrMinor)
    }

    @Test("Handles missing Display Name by falling back to Identifier")
    func missingDisplayNameFallback() {
        let rawRecommended: [[String: Any]] = [
            [
                "Display Version": "26.7.3",
                "Identifier": "MSU_UPDATE_25G342_full_26.7.3_major"
            ]
        ]

        let updates = UpdateClassifier.parseRecommendedUpdates(rawRecommended)
        #expect(updates.count == 1)
        #expect(updates[0].classification == .majorOSUpgrade)
    }
}
