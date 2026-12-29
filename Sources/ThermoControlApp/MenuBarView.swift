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
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("ThermoControl")
                        .font(.headline)
                        .layoutPriority(1)
                    Spacer(minLength: 4)
                    stateIndicator
                }
                if let explanation = appState.fanExplanation {
                    Text(explanation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(appState.externalHold == nil ? explanation
                              : "\(explanation). Select Apple Default or another profile to release.")
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)

            Divider()

            if appState.daemonUnreachable {
                // Daemon not answering — nothing in the app can touch the fans, so
                // this takes over the top of the menu and offers a one-click fix.
                // The version banner is moot while it's unreachable.
                DaemonDownBanner(onRestart: { appState.restartDaemon() })
                Divider()
            } else {
                // Update-needed banner — shown whenever the daemon is out of sync.
                // Persistent (no dismiss): a stale daemon should keep nagging.
                if let daemonVersion = appState.daemonVersionMismatch {
                    DaemonUpdateBanner(daemonVersion: daemonVersion)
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
                TemperatureRow(label: "CPU", value: appState.thermalPeaks.cpu, fahrenheit: appState.useFahrenheit,
                               history: appState.temperatureTrends.cpu)
                TemperatureRow(label: "GPU", value: appState.thermalPeaks.gpu, fahrenheit: appState.useFahrenheit,
                               history: appState.temperatureTrends.gpu)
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

            Divider().padding(.vertical, 4)

            actionRow("ThermoControl Settings…", shortcut: "⌘,", action: openSettings)
            actionRow("Quit ThermoControl", shortcut: "⌘Q") { NSApp.terminate(nil) }
                .padding(.bottom, 7)
        }
        .frame(width: 284)
    }

    // MARK: - Helpers

    private var profileRows: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(appState.availableProfiles) { profile in
                let selected = profile.id == appState.activeProfile.id
                // A selected Apple Default row can still be clicked to release a CLI hold.
                Button {
                    appState.selectProfile(profile)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: profileIcon(profile))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                            .frame(width: 26, height: 26)
                            .background(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary),
                                        in: Circle())
                            .accessibilityHidden(true)
                        Text(profileName(profile)).lineLimit(1)
                        Spacer()
                        Text(profileCaption(profile))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 1)
                }
                .buttonStyle(MenuRowStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(profileHelp(profile))
            }
        }
    }

    private func actionRow(_ title: String, shortcut: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Text(shortcut)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 3)
        }
        .buttonStyle(MenuRowStyle())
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
                .lineLimit(1)
            Text("·").foregroundStyle(.secondary).accessibilityHidden(true)
            Text(appState.thermalPressure.rawValue)
                .foregroundStyle(pressureColor)
                .fixedSize()
                .accessibilityLabel("Thermal pressure: \(appState.thermalPressure.rawValue)")
        }
        .font(.caption)
    }

    private var pressureColor: Color {
        switch appState.thermalPressure {
        case .nominal, .unknown: return .secondary
        case .fair: return .yellow
        case .serious: return .orange
        case .critical: return .red
        }
    }

    private func profileIcon(_ profile: FanProfile) -> String {
        switch profile.id {
        case FanProfile.silent.id: return "gearshape"
        case FanProfile.smart.id: return "sparkles"
        case FanProfile.balanced.id: return "fan"
        case FanProfile.performance.id: return "gauge.with.dots.needle.67percent"
        case FanProfile.max.id: return "wind"
        default: return "slider.horizontal.3"
        }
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

private struct MenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .padding(.horizontal, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(isEnabled ? 1 : 0.5)
                .background {
                    if isEnabled && (hovering || configuration.isPressed) {
                        RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                    }
                }
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .padding(.horizontal, 5)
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
    var history: TemperatureHistory.Series?

    var body: some View {
        HStack {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer()
            if let history, let range = history.range {
                TemperatureSparkline(series: history, range: range, color: value.map(tempColor) ?? .secondary,
                                     fahrenheit: fahrenheit)
                    .equatable()
            }
            if let tempC = value {
                Text(displayTemperature(tempC, fahrenheit: fahrenheit))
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

private struct TemperatureSparkline: View, Equatable {
    let series: TemperatureHistory.Series
    let range: ClosedRange<Float>
    let color: Color
    let fahrenheit: Bool

    var body: some View {
        let summary = "Last 10 min: min \(displayTemperature(range.lowerBound, fahrenheit: fahrenheit)), "
            + "max \(displayTemperature(range.upperBound, fahrenheit: fahrenheit))"
        Canvas { context, size in
            var path = Path()
            let span = max(range.upperBound - range.lowerBound, 1)
            let midpoint = (range.lowerBound + range.upperBound) / 2
            var previousX: Double?
            for sample in series.points {
                guard let value = sample.value else {
                    previousX = nil
                    continue
                }
                let point = CGPoint(x: 1 + (size.width - 2) * sample.x,
                                    y: size.height / 2 - (size.height - 2) * CGFloat((value - midpoint) / span))
                if let previousX, sample.x - previousX <= TemperatureHistory.gapFraction {
                    path.addLine(to: point)
                } else {
                    path.move(to: CGPoint(x: point.x - 0.1, y: point.y))
                    path.addLine(to: point)
                }
                previousX = sample.x
            }
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 60, height: 12)
        .contentShape(Rectangle())
        .help(summary)
        .accessibilityLabel(summary)
    }
}

private func displayTemperature(_ celsius: Float, fahrenheit: Bool) -> String {
    let display = fahrenheit ? celsius * 9 / 5 + 32 : celsius
    return "\(String(format: "%.1f", display))°\(fahrenheit ? "F" : "C")"
}
