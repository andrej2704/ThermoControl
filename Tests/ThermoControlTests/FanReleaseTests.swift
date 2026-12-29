import Testing
@testable import ThermoControlCore

struct FanReleaseTests {
    @Test func allFansSkipUnlockOnlyWhenEveryModeIsManual() throws {
        let cases: [[UInt8?]] = [[1, 1], [1, 3], [1, nil], [0, 1]]
        for modes in cases {
            var unlocks: [Int] = []
            try FanControl.unlockIfNeeded(count: modes.count, readMode: { modes[$0] }) {
                unlocks.append($0)
            }
            #expect(unlocks == (modes == [1, 1] ? [] : [2]))
        }
    }

    @Test func releaseWaitsForHardwareAndStopsWithinTheReadBudget() throws {
        var readings = [true, false]
        var waits = 0
        try FanControl.confirmRelease(readManual: { readings.removeFirst() }, wait: { waits += 1 })
        #expect(readings.isEmpty)
        #expect(waits == 1)

        waits = 0
        #expect(throws: ThermoControlError.self) {
            try FanControl.confirmRelease(readManual: { true }, wait: { waits += 1 })
        }
        #expect(waits == 2)
    }

    @Test func rejectedModeStillReleasesOtherFansAndFtstWithoutTouchingTargets() {
        var keys: [String] = []
        #expect(throws: ThermoControlError.self) {
            try FanControl.releaseFanModes(count: 2, modeKeyTemplate: "F%dMd", hasFtst: true) {
                keys.append($0)
                return $0 != "F0Md"
            }
        }
        #expect(keys == ["F0Md", "F1Md", "Ftst"])
    }

    @Test func rejectedFtstIsNotSuccess() {
        #expect(throws: ThermoControlError.self) {
            try FanControl.releaseFanModes(count: 1, modeKeyTemplate: "F%dMd", hasFtst: true) {
                $0 != "Ftst"
            }
        }
    }
}
