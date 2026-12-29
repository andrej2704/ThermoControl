import Testing

@testable import ThermoControlCore

@Suite("Menu bar fields")
struct MenuBarFieldsTests {
    @Test func displayModePersistence() {
        #expect(MenuBarDisplayMode(persistedValue: nil) == .temperature)
        #expect(MenuBarDisplayMode(persistedValue: "unknown") == .temperature)
        for mode in MenuBarDisplayMode.allCases {
            #expect(MenuBarDisplayMode(persistedValue: mode.rawValue) == mode)
        }
    }

    @Test func readoutOmitsUnselectedFields() {
        let readings = fans([0, 3001])
        let temperature = MenuBarFields(mode: .temperature, temperature: 58, fahrenheit: false, fans: readings)
        let rpm = MenuBarFields(mode: .fanRPM, temperature: 58, fahrenheit: false, fans: readings)
        let both = MenuBarFields(mode: .both, temperature: 58, fahrenheit: false, fans: readings)
        #expect(temperature.text == " 58°")
        #expect(rpm.text == "1501")
        #expect(both.text == "1501  58°")
    }

    @Test func columnsKeepTheirWidthAsReadingsChange() {
        for fahrenheit in [false, true] {
            let cold = MenuBarFields(mode: .both, temperature: nil, fahrenheit: fahrenheit, fans: [])
            let slow = MenuBarFields(mode: .both, temperature: 99, fahrenheit: fahrenheit, fans: fans([999]))
            let fast = MenuBarFields(mode: .both, temperature: fahrenheit ? 1824 : 999,
                                     fahrenheit: fahrenheit, fans: fans([1000]))
            #expect(cold.rpm == nil)
            #expect(Set([cold.text.count, slow.text.count, fast.text.count]).count == 1)
        }
        let stopped = MenuBarFields(mode: .fanRPM, temperature: nil, fahrenheit: false,
                                    fans: fans([0], maxRPM: 12000))
        let full = MenuBarFields(mode: .fanRPM, temperature: nil, fahrenheit: false,
                                 fans: fans([12000], maxRPM: 12000))
        #expect(stopped.text == "    0")
        #expect(full.text == "12000")
    }

    private func fans(_ readings: [Int], maxRPM: Int = 6000) -> [ThermalStatus.FanStatus] {
        readings.enumerated().map { index, rpm in
            ThermalStatus.FanStatus(index: index, actualRPM: rpm, targetRPM: 0,
                                    minRPM: 1500, maxRPM: maxRPM, mode: "auto")
        }
    }
}
