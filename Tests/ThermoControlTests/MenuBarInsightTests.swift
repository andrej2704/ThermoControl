import Foundation
import Testing

@testable import ThermoControlApp
import ThermoControlCore

@Suite("Menu bar insights")
struct MenuBarInsightTests {
    private let peaks = ThermalPeaks(temperatures: ["TC1": 60, "Tp1": 72, "Tg1": 70, "TM1": 95])
    private let running = MonitorState.active(profileName: "Smart")

    @Test func activeLineUsesTargetAndDrivingSensor() {
        let insight = FanInsight(targetFraction: 0.45, temperatureRate: 0.5)
        #expect(insight.explanation(state: running, handsOff: false, hold: nil, peaks: peaks,
                                    fahrenheit: false) == "Fans 45% · CPU 72°C rising")
        let gpu = ThermalPeaks(temperatures: ["TC1": 60, "TG1": 80])
        let cooling = FanInsight(targetFraction: 0.446, temperatureRate: -0.5)
        #expect(cooling.explanation(state: running, handsOff: false, hold: nil, peaks: gpu,
                                    fahrenheit: true) == "Fans 45% · GPU 176°F falling")
    }

    @Test func hidesWhenMacOSControlsFans() {
        let insight = FanInsight(targetFraction: 0.45)
        #expect(insight.explanation(state: running, handsOff: true, hold: nil, peaks: peaks,
                                    fahrenheit: false) == nil)
        #expect(insight.explanation(state: .idle, handsOff: false, hold: nil, peaks: peaks,
                                    fahrenheit: false) == nil)
    }

    @Test func terminalHoldAndSafetyOverrideTakePrecedence() {
        let insight = FanInsight()
        let hot = ThermalPeaks(temperatures: ["TC1": 96])
        let hold = DaemonHoldState(command: "setfan 1 2000", owner: "cli")
        let suspended = DaemonHoldState(command: hold.command, owner: "cli", safetySuspended: true)
        #expect(insight.explanation(state: .idle, handsOff: true, hold: hold, peaks: peaks,
                                    fahrenheit: false) == "Held from Terminal: fan 1 at 2000 RPM")
        #expect(insight.explanation(state: .idle, handsOff: true, hold: suspended, peaks: hot,
                                    fahrenheit: false) == "Safety floor: fans at max (CPU 96°C)")
        #expect(insight.explanation(state: .safetyOverride, handsOff: true, hold: nil, peaks: hot,
                                    fahrenheit: false) == "Safety floor: fans at max (CPU 96°C)")
    }

    @Test func historyDownsamplesAndKeepsMissingSensorsAsGaps() throws {
        var history = TemperatureHistory()
        let start = ContinuousClock.now
        let first = history.record(peaks, at: start)
        let skipped = history.record(ThermalPeaks(temperatures: ["TC1": 100]), at: start + .seconds(4))
        let next = history.record(ThermalPeaks(temperatures: ["TC1": 60]), at: start + .seconds(5))
        let snapshot = try #require(next)

        #expect(first?.cpu.range == 72...72)
        #expect(skipped == nil)
        #expect(snapshot.cpu.points.map(\.value) == [72, 60])
        #expect(snapshot.cpu.range == 60...72)
        #expect(snapshot.gpu.points.map(\.value) == [70, nil])
        #expect(snapshot.gpu.range == 70...70)
    }

    @Test func historyWrapsChronologicallyAndDropsExpiredSamples() throws {
        var history = TemperatureHistory()
        let start = ContinuousClock.now
        var latest: TemperatureHistory.Snapshot?
        for index in 0...124 {
            let peaks = ThermalPeaks(temperatures: ["TC1": Float(index)])
            latest = history.record(peaks, at: start + .seconds(index * 5))
        }
        let snapshot = try #require(latest)
        #expect(snapshot.cpu.points.map(\.value) == (4...124).map { Float($0) })
        #expect(snapshot.cpu.points.first?.x == 0)
        #expect(snapshot.cpu.points.last?.x == 1)
        #expect(snapshot.cpu.range == 4...124)

        let afterGap = history.record(peaks, at: start + .seconds(1221))
        #expect(afterGap?.cpu.points.map(\.value) == [72])
        #expect(afterGap?.cpu.range == 72...72)
    }

    @Test(arguments: [
        (ProcessInfo.ThermalState.nominal, "Nominal"), (.fair, "Fair"),
        (.serious, "Serious"), (.critical, "Critical")
    ])
    func mapsSystemThermalPressure(state: ProcessInfo.ThermalState, label: String) {
        #expect(ThermalPressure(state).rawValue == label)
    }
}
