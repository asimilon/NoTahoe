import AppKit
import NoTahoeCore
import SwiftUI

@main
struct NoTahoeApp: App {
    @State private var monitor: UpdateMonitor

    init() {
        let monitor = UpdateMonitor()
        _monitor = State(initialValue: monitor)
        NSApplication.shared.setActivationPolicy(.accessory)
        monitor.start()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(monitor: monitor)
        } label: {
            Image(systemName: menuBarIconName)
                .accessibilityLabel("NoTahoe: \(monitor.status.title)")
        }
        .menuBarExtraStyle(.window)
    }

    private var menuBarIconName: String {
        switch monitor.status {
        case .monitoringNoSequoia:
            return "checkmark.shield"
        case .sequoiaUpdateAvailable:
            return "arrow.down.circle.fill"
        case .paused:
            return "pause.circle"
        case .checking:
            return "arrow.triangle.2.circlepath"
        }
    }
}
