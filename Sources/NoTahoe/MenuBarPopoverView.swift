import NoTahoeCore
import SwiftUI

struct MenuBarPopoverView: View {
    let monitor: UpdateMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
            Divider()
            updatesSection
            statsSection

            if let error = monitor.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()
            controlsSection
        }
        .padding(14)
        .frame(width: 320)
    }

    // MARK: - Sections

    private var headerSection: some View {
        HStack(spacing: 10) {
            Image(systemName: statusIcon)
                .font(.title2)
                .foregroundStyle(statusColor)

            VStack(alignment: .leading, spacing: 2) {
                Text("NoTahoe")
                    .font(.headline)
                Text(monitor.status.title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
    }

    @ViewBuilder
    private var updatesSection: some View {
        if !monitor.pendingSequoiaUpdates.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Pending Sequoia / Minor Updates")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)

                ForEach(monitor.pendingSequoiaUpdates) { update in
                    HStack {
                        Image(systemName: "arrow.down.circle.fill")
                            .foregroundStyle(.orange)
                            .font(.caption)
                        Text(update.displayName)
                            .font(.callout)
                            .lineLimit(1)
                        Spacer()
                        if let version = update.version, !version.isEmpty {
                            Text(version)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Text("System Settings badge is preserved so you don't miss these updates.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(8)
            .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        } else if !monitor.pendingMajorUpgrades.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Suppressed Major Upgrade")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                ForEach(monitor.pendingMajorUpgrades) { upgrade in
                    HStack {
                        Image(systemName: "bell.slash.fill")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                        Text(upgrade.displayName)
                            .font(.callout)
                            .lineLimit(1)
                        Spacer()
                        if let version = upgrade.version, !version.isEmpty {
                            Text(version)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(8)
            .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var statsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Suppressed Nags")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(monitor.suppressedCount)")
                    .font(.caption.monospacedDigit().weight(.medium))
            }

            HStack {
                Text("Last Suppressed")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(formattedDate(monitor.lastSuppressedDate))
                    .font(.caption)
            }

            HStack {
                Text("Last Checked")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(formattedDate(monitor.lastCheckedDate))
                    .font(.caption)
            }
        }
    }

    private var controlsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    monitor.checkNow()
                } label: {
                    HStack(spacing: 6) {
                        if monitor.isChecking {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text("Check Now")
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(monitor.isChecking)

                Button {
                    monitor.togglePause()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: monitor.isPaused ? "play.fill" : "pause.fill")
                        Text(monitor.isPaused ? "Resume" : "Pause")
                    }
                    .frame(maxWidth: .infinity)
                }
            }

            Divider()

            Toggle(
                "Launch at Login",
                isOn: Binding(
                    get: { monitor.launchAtLogin },
                    set: { monitor.setLaunchAtLogin($0) }
                )
            )
            .toggleStyle(.switch)
            .controlSize(.small)

            Divider()

            Button(role: .destructive) {
                monitor.quit()
            } label: {
                Text("Quit NoTahoe")
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
        }
    }

    // MARK: - Helpers

    private var statusIcon: String {
        switch monitor.status {
        case .monitoringNoSequoia:
            return "checkmark.shield.fill"
        case .sequoiaUpdateAvailable:
            return "arrow.down.circle.fill"
        case .paused:
            return "pause.circle.fill"
        case .checking:
            return "arrow.triangle.2.circlepath.circle.fill"
        }
    }

    private var statusColor: Color {
        switch monitor.status {
        case .monitoringNoSequoia:
            return .green
        case .sequoiaUpdateAvailable:
            return .orange
        case .paused:
            return .secondary
        case .checking:
            return .blue
        }
    }

    private func formattedDate(_ date: Date?) -> String {
        guard let date else { return "Never" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}
