//
//  MenuBarView.swift
//  ThermoControl
//
//  Menu bar dropdown content.
//

import SwiftUI
import ThermoControlCore

struct MenuBarView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack {
                Text("ThermoControl")
                    .font(.headline)
                Spacer()
                stateIndicator
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)

            Divider()

            if appState.daemonUnreachable {
                // Daemon not answering — nothing in the app can touch the fans, so
                // this takes over the top of the menu and offers a one-click fix.
                // The version/hold banners are moot while it's unreachable.
                DaemonDownBanner(onRestart: { appState.restartDaemon() })
                Divider()
            } else {
                // Update-needed banner — shown whenever the daemon is out of sync.
                // Persistent (no dismiss): a stale daemon should keep nagging.
                if let daemonVersion = appState.daemonVersionMismatch {
                    DaemonUpdateBanner(daemonVersion: daemonVersion)
                    Divider()
                }

                // CLI-hold banner — the app is reflecting a hold set from the
                // terminal and won't adjust fans until the user selects a profile.
                if let hold = appState.externalHold {
                    ExternalHoldBanner(hold: hold)
                    Divider()
                }

                // Update-available banner — informational, lowest priority. Suppressed
                // while "Update needed" (daemon out of sync) shows, so two update-ish
                // banners never stack; can coexist with a CLI hold.
                if appState.daemonVersionMismatch == nil, let update = appState.availableUpdate {
                    UpdateAvailableBanner(update: update, onDismiss: { appState.dismissUpdate() })
                    Divider()
                }
            }

            // Fan speeds
            if let status = appState.latestStatus {
                SectionHeader(title: "FANS")
                ForEach(status.fans, id: \.index) { fan in
                    HStack {
                        Text(fan.panelName(fanCount: status.fans.count))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(fan.actualRPM) RPM")
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                        Text(fan.percentOfMaxRPM.map { "\($0)%" } ?? "—")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 36, alignment: .trailing)
                            .accessibilityLabel(fan.percentOfMaxRPM.map { "\($0) percent of maximum speed" }
                                                ?? "Maximum speed unavailable")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 1)
                }

                Divider().padding(.vertical, 4)

                // Temperatures
                SectionHeader(title: "TEMPERATURES")
                TemperatureRow(label: "CPU", value: peakTemp(prefixes: ["TC", "Tp"]), fahrenheit: appState.useFahrenheit)
                TemperatureRow(label: "GPU", value: peakTemp(prefixes: ["TG", "Tg"]), fahrenheit: appState.useFahrenheit)
                TemperatureRow(label: "RAM", value: peakTemp(prefixes: ["TR", "Tm", "TM"]), fahrenheit: appState.useFahrenheit)
                TemperatureRow(label: "SSD", value: peakTemp(prefixes: ["TH"]), fahrenheit: appState.useFahrenheit)
                TemperatureRow(label: "Ambient", value: peakTemp(prefixes: ["TA"]), fahrenheit: appState.useFahrenheit)
            } else {
                Text("Reading sensors...")
                    .foregroundStyle(.secondary)
                    .padding(12)
            }

            Divider().padding(.vertical, 4)

            SectionHeader(title: "PROFILE")
            Group {
                if appState.availableProfiles.count > FanProfile.menuBarProfiles.count {
                    ScrollView { profileRows }
                        .scrollContentBackground(.hidden)
                        .frame(height: 148)
                } else {
                    profileRows
                }
            }
            .disabled(appState.isResettingToAppleDefault)
            .padding(.horizontal, 12)

            Divider().padding(.vertical, 4)

            SectionHeader(title: "SETTINGS")
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("Temperature units") {
                    Picker("Temperature units", selection: $appState.useFahrenheit) {
                        Text("°C").tag(false)
                        Text("°F").tag(true)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                Picker("Menu bar shows", selection: $appState.menuBarDisplayMode) {
                    Text("Temperature").tag(MenuBarDisplayMode.temperature)
                    Text("Fan RPM").tag(MenuBarDisplayMode.fanRPM)
                    Text("Both").tag(MenuBarDisplayMode.both)
                }
                .pickerStyle(.menu)
                Picker("Auto-revert", selection: $appState.autoRevertDelay) {
                    ForEach(AutoRevertDelay.allCases, id: \.self) { delay in
                        Text(delay == .off ? "Off" : "\(delay.rawValue) min").tag(delay)
                    }
                }
                .pickerStyle(.menu)
                .disabled(appState.isResettingToAppleDefault)
                .help("Return the app profile to Apple Default without clearing a Terminal hold.")
                if appState.activeProfile.id == FanProfile.smart.id {
                    LabeledContent("Smart tuning", value: appState.activeProfile == .smart ? "Built-in" : "smart.json")
                        .help("Click the Smart row to reload its optional settings file.")
                }
                Toggle("Launch at Login", isOn: $appState.launchAtLogin)
                Toggle("Check for updates", isOn: $appState.checksForUpdates)
            }
            .controlSize(.small)
            .padding(.horizontal, 12)

            Divider().padding(.vertical, 4)

            Button(action: { NSApp.terminate(nil) }) {
                Text("Quit ThermoControl")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
        .frame(width: 284)
    }

    // MARK: - Helpers

    private var profileRows: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(appState.availableProfiles) { profile in
                let selected = profile.id == appState.activeProfile.id
                // A selected Apple Default row can still be clicked to release a CLI hold.
                Button {
                    appState.selectProfile(profile)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                            .accessibilityHidden(true)
                        Text(profileName(profile)).lineLimit(1)
                        Spacer()
                        Text(profileCaption(profile))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(profileHelp(profile))
            }
        }
    }

    private var stateIndicator: some View {
        HStack(spacing: 4) {
            if appState.monitorState == .safetyOverride {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .accessibilityLabel("Thermal safety override active")
                    .help("Thermal safety override active")
            }
            Text(profileName(appState.activeProfile))
                .foregroundStyle(.secondary)
        }
        .font(.caption)
    }

    private func profileName(_ profile: FanProfile) -> String {
        profile.id == FanProfile.silent.id ? "Apple Default" : profile.name
    }

    private func profileCaption(_ profile: FanProfile) -> String {
        let curve = profile.curve
        if curve.handsOff { return "macOS controls fans" }
        if profile.id == FanProfile.smart.id { return "Responds to rising heat" }
        let start = formattedTemperature(curve.startTemp)
        let percent = Int((curve.maxRPMPercent * 100).rounded())
        if curve.instantEngage { return "\(percent)% at \(start)" }
        return "Starts \(start), \(percent)% at \(formattedTemperature(curve.ceilingTemp))"
    }

    private func profileHelp(_ profile: FanProfile) -> String {
        let curve = profile.curve
        if curve.handsOff { return "Returns fan control to macOS." }
        if profile.id == FanProfile.smart.id {
            return "Adapts fan speed to temperature and how fast it is rising."
        }
        let start = formattedTemperature(curve.startTemp)
        let duration = Int(curve.sustainedTriggerSec)
        let percent = Int((curve.maxRPMPercent * 100).rounded())
        if curve.instantEngage {
            return "Jumps to \(percent)% speed after \(duration) seconds at or above \(start)."
        }
        return "Fans start after \(duration) seconds at or above \(start) and ramp toward \(percent)% speed at \(formattedTemperature(curve.ceilingTemp))."
    }

    private func formattedTemperature(_ celsius: Float) -> String {
        appState.useFahrenheit ? "\(Int(celsius * 9 / 5 + 32))°F" : "\(Int(celsius))°C"
    }

    private func peakTemp(prefixes: [String]) -> Float? {
        guard let temps = appState.latestStatus?.temperatures else { return nil }
        let values = temps.filter { key, _ in prefixes.contains(where: { key.hasPrefix($0) }) }.values
        return values.max()
    }
}

// MARK: - Subviews

/// Banner shown when a hold was set from the CLI. Explains what's pinned and how
/// to release it without needing to know any terminal commands.
private struct ExternalHoldBanner: View {
    let hold: DaemonHoldState

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Fans held from Terminal", systemImage: "terminal.fill")
                .font(.caption.bold())
                .foregroundStyle(.orange)

            Text(describe(hold.command))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("Select Apple Default or another profile to release.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12))
    }

    private func describe(_ command: String?) -> String {
        let parts = (command ?? "").split(separator: " ").map(String.init)
        switch parts.first {
        // Approximate language on purpose: the held value is the fan's TARGET, but the
        // RPM shown in the fan rows is the actual tach, which hovers ~1% around it. Exact
        // wording ("pinned to 3500") next to a row reading 3488/3512 looks like a bug.
        case "max":
            return "Fans are held at maximum. The app won't adjust them until you take over."
        case "set" where parts.count > 1:
            return "Fans are held at about \(parts[1]) RPM. The app won't adjust them until you take over."
        case "setfan" where parts.count > 2:
            return "Fan \(parts[1]) is held at about \(parts[2]) RPM. The app won't adjust fans until you take over."
        default:
            return "Fans are held manually. The app won't adjust them until you take over."
        }
    }
}

/// Non-modal in-menu banner telling the user the background daemon is out of
/// sync and exactly how to fix it. Command is selectable so it can be copied.
private struct DaemonUpdateBanner: View {
    let daemonVersion: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Update needed", systemImage: "exclamationmark.triangle.fill")
                .font(.caption.bold())
                .foregroundStyle(.orange)

            Text("The background service is running \(daemonVersion), but the app is \(ThermoControlVersion.current). Fan control may not match what you set until they're re-synced.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("Run this in Terminal:")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.top, 2)
                .fixedSize(horizontal: false, vertical: true)

            Text("sudo thermocontrol install")
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.15)))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12))
    }
}

/// Shown when a newer ThermoControl release exists than the installed build. Purely
/// informational (blue, not the orange "Update needed"): it tells the user an update
/// shipped and how to get it. Dismissible
/// per-version via "Later".
private struct UpdateAvailableBanner: View {
    let update: AvailableUpdate
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Update available", systemImage: "arrow.down.circle.fill")
                .font(.caption.bold())
                .foregroundStyle(.blue)

            Text("ThermoControl \(update.version) is available. You have \(ThermoControlVersion.current).")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("Update with:")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.top, 2)
                .fixedSize(horizontal: false, vertical: true)

            Text("git pull && ./setup.sh")
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.15)))

            HStack {
                if let url = URL(string: update.url) {
                    Link("What's new", destination: url)
                        .font(.caption2)
                }
                Spacer()
                Button("Later", action: onDismiss)
                    .buttonStyle(.plain)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.blue.opacity(0.12))
    }
}

/// Shown when the daemon has stopped answering — fan control is impossible until
/// it's back. Offers a one-click restart (launchd kickstart via a macOS admin
/// prompt). The daemon's KeepAlive usually restarts it on its own, so this is the
/// manual nudge for the rare stuck case; it never asks the user to reinstall.
private struct DaemonDownBanner: View {
    let onRestart: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Fan control unavailable", systemImage: "exclamationmark.octagon.fill")
                .font(.caption.bold())
                .foregroundStyle(.red)

            Text("The background service isn't responding, so profiles and Default can't change the fans right now.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button(action: onRestart) {
                Label("Restart daemon", systemImage: "arrow.clockwise")
                    .font(.caption.bold())
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .padding(.top, 2)

            Text("Asks for your password once. If it doesn't come back right away, it will keep retrying on its own.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.12))
    }
}

private struct SectionHeader: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.bottom, 2)
    }
}

private struct TemperatureRow: View {
    let label: String
    let value: Float?
    var fahrenheit: Bool = false

    var body: some View {
        HStack {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer()
            if let tempC = value {
                let display = fahrenheit ? tempC * 9 / 5 + 32 : tempC
                let unit = fahrenheit ? "F" : "C"
                Text("\(String(format: "%.1f", display))°\(unit)")
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(tempColor(tempC))
            } else {
                Text("—")
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 1)
    }

    /// Color thresholds always based on °C
    private func tempColor(_ temp: Float) -> Color {
        if temp >= 90 { return .red }
        if temp >= 75 { return .orange }
        if temp >= 60 { return .yellow }
        return .primary
    }
}
