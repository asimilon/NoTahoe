# NoTahoe

A lightweight, non-sandboxed macOS Menu Bar application (SwiftUI `MenuBarExtra` + AppKit) that selectively suppresses the System Settings Dock notification badge and Notification Center nags for the **macOS Tahoe** major OS upgrade while preserving badges and notifications for **macOS Sequoia** updates (point releases, Rapid Security Responses, Safari, Command Line Tools, XProtect, etc.).

## How It Works

1. **Update Detection (Sequoia vs. Tahoe)**
   - Reads `RecommendedUpdates` from `/Library/Preferences/com.apple.SoftwareUpdate.plist` and runs `/usr/sbin/softwareupdate -l` asynchronously.
   - Classifies each pending update into either:
     - **Major OS Upgrade** (`macOS Tahoe` / version `26.x+` / `_major` MSU identifiers)
     - **Sequoia / Minor Update** (macOS `15.x` point releases, Rapid Security Responses, Safari, Command Line Tools, XProtect, etc.)
   - If **any** Sequoia or minor update is pending, NoTahoe leaves the System Settings badge untouched and highlights the available updates in the Menu Bar popover.
   - If **only** macOS Tahoe (or no updates) is pending, NoTahoe suppresses the badge.

2. **Badge & Notification Suppression**
   - Watches `~/Library/Preferences` and `/Library/Preferences` via `DispatchSource` file-system monitoring (plus a 60-second fallback timer) to catch atomic preference writes from `cfprefsd`.
   - When `AttentionPrefBundleIDs["com.apple.preferences.softwareupdate"]` in `com.apple.systempreferences` becomes non-zero and no Sequoia/minor updates are pending:
     - Resets `AttentionPrefBundleIDs["com.apple.preferences.softwareupdate"]` to `0` via `CFPreferences`.
     - Posts the `com.apple.systempreferences.refreshdocktile` distributed notification so System Settings' Dock tile plugin (`SystemPreferencesDockTile.docktileplugin`) immediately re-reads `AttentionPrefBundleIDs` and clears the badge without restarting the Dock.
   - Independently of the Dock badge, keeps `UserNotificationDate` and `MajorOSUserNotificationDate` in `com.apple.SoftwareUpdate` pinned to the **recent past** (`now - 60s`, refreshed hourly) and syncs `AvailableUpdatesNotificationProductKey` to the pending Tahoe product key. (Sequoia's `SoftwareUpdateNotificationManager` explicitly treats future dates like `2035-01-01` as expired and immediately posts a toast, whereas a recent-past timestamp satisfies `lastDate <= now < lastDate + interval`.) When a real Sequoia update is detected, `UserNotificationDate` is cleared so macOS can notify you normally.

## Features

- **Menu Bar Only (`LSUIElement`)**: No Dock icon for NoTahoe itself.
- **Dynamic Status & Icon**: Clearly indicates `Monitoring (No Sequoia updates)`, `Sequoia Update Available` (with the list of pending updates), or `Paused`.
- **Suppression Stats**: Displays when the Tahoe badge was last suppressed and the total count of suppressed nags.
- **Controls**: **Check Now**, **Pause / Resume Monitoring**, **Launch at Login** (`SMAppService.mainApp`), and **Quit**.

## Requirements & macOS Limitations

- **macOS 15 Sequoia** (Universal binary: `arm64` + `x86_64`, runs on both Apple Silicon and Intel Macs).
- **Non-sandboxed**: Modifying `com.apple.systempreferences` / `com.apple.SoftwareUpdate` preferences requires running outside the App Sandbox.
- **No Dock Restart Required**: Badge updates are triggered directly via `DistributedNotificationCenter` (`com.apple.systempreferences.refreshdocktile`), so clearing the badge does not restart the Dock or interrupt Spaces/Mission Control.
- **Launch at Login**: `SMAppService.mainApp` only works when running from the built `NoTahoe.app` bundle (not via `swift run`).
- **System-wide vs. Per-user Notification Dates**: `UserNotificationDate` / `MajorOSUserNotificationDate` are written to the current user's `com.apple.SoftwareUpdate` domain.

## Building & Running

### Run Unit Tests
```bash
swift test
```

### Build the Standalone `.app` Bundle
```bash
chmod +x scripts/build-app.sh
./scripts/build-app.sh
```

This builds a universal (`arm64` + `x86_64`) release binary, assembles `build/NoTahoe.app`, and ad-hoc signs it. To build only for your current architecture, pass `--native`:
```bash
./scripts/build-app.sh --native
```

Move `build/NoTahoe.app` to `/Applications` and open it:
```bash
cp -R build/NoTahoe.app /Applications/
open /Applications/NoTahoe.app
```

## Download

A pre-built universal (`arm64` + `x86_64`) build of `NoTahoe.app` is available to download from the **Releases** section of this GitHub repository.

Because the build is not signed with an Apple Developer certificate or notarized, macOS Gatekeeper will quarantine the downloaded app. After unzipping and moving `NoTahoe.app` to `/Applications`, remove the quarantine attribute before opening it:

```bash
xattr -dr com.apple.quarantine /Applications/NoTahoe.app
```

## Credits

- App icon source photo: [PxHere #1489901](https://pxhere.com/en/photo/1489901) (CC0 Public Domain).

## License

Licensed under the [GNU General Public License v3.0](LICENSE).
