import Testing
@testable import ThermoControlCore

struct SafetyOverrideGateTests {
    @Test func requiresThreeConsecutiveHotReadings() {
        var gate = SafetyOverrideGate()
        let peaks: [Float] = [95, 98, 94.9, 97, 96, 0, 95, 95]
        for peak in peaks {
            let shouldOverride = gate.shouldOverride(peakTemp: peak, alreadyActive: false)
            #expect(!shouldOverride)
        }
        let shouldOverride = gate.shouldOverride(peakTemp: 95, alreadyActive: false)
        #expect(shouldOverride)
    }

    @Test func keepsAnActiveOverrideUntilBelowTheHysteresisBand() {
        var gate = SafetyOverrideGate()
        let held = gate.shouldOverride(peakTemp: 90, alreadyActive: true)
        let cooled = gate.shouldOverride(peakTemp: 89.9, alreadyActive: true)
        let spike = gate.shouldOverride(peakTemp: 100, alreadyActive: false)
        #expect(held)
        #expect(!cooled)
        #expect(!spike)
    }
}
