import SwiftUI
import ThermoControlCore

struct ThermoControlSettingsView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        Form {
            Picker("Temperature units", selection: $appState.useFahrenheit) {
                Text("°C").tag(false)
                Text("°F").tag(true)
            }
            .pickerStyle(.segmented)
            Picker("Menu bar shows", selection: $appState.menuBarDisplayMode) {
                Text("Temperature").tag(MenuBarDisplayMode.temperature)
                Text("Fan RPM").tag(MenuBarDisplayMode.fanRPM)
                Text("Both").tag(MenuBarDisplayMode.both)
            }
            Picker("Auto-revert", selection: $appState.autoRevertDelay) {
                ForEach(AutoRevertDelay.allCases, id: \.self) { delay in
                    Text(delay == .off ? "Off" : "\(delay.rawValue) min").tag(delay)
                }
            }
            .disabled(appState.isResettingToAppleDefault)
            .help("Return the app profile to Apple Default without clearing a Terminal hold.")
            if appState.activeProfile.id == FanProfile.smart.id {
                LabeledContent("Smart tuning", value: appState.activeProfile == .smart ? "Built-in" : "smart.json")
                    .help("Click the Smart row to reload its optional settings file.")
            }
            Toggle("Launch at Login", isOn: $appState.launchAtLogin)
            Toggle("Check for updates", isOn: $appState.checksForUpdates)
        }
        .formStyle(.grouped)
        .frame(width: 420, height: 310)
    }
}
