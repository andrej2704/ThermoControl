import Testing
@testable import ThermoControlCore

struct FanOffGateTests {
    @Test func firstColdSampleDoesNotCountAsElapsedTime() {
        var gate = FanOffGate()
        let results = (0...20).map {
            gate.shouldRelease(temp: 50, stopTemp: 50, now: Double($0) / 4)
        }
        #expect(results.dropLast().allSatisfy { !$0 })
        #expect(results.last == true)
    }

    @Test(arguments: [51 as Float, 0, .nan])
    func warmingOrMissingReadingRestartsWindow(interruption: Float) {
        var gate = FanOffGate()
        for sample in 0..<20 {
            _ = gate.shouldRelease(temp: 49, stopTemp: 50, now: Double(sample) / 4)
        }
        _ = gate.shouldRelease(temp: interruption, stopTemp: 50, now: 5)
        let released = gate.shouldRelease(temp: 49, stopTemp: 50, now: 5.25)
        #expect(!released)
    }

    @Test func missingTicksCannotConfirmSustainedCold() {
        var gate = FanOffGate()
        _ = gate.shouldRelease(temp: 49, stopTemp: 50, now: 0)
        let released = gate.shouldRelease(temp: 49, stopTemp: 50, now: 6)
        #expect(!released)
    }
}
