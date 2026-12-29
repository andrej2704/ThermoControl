import Testing
@testable import ThermoControlCore

struct FanReleaseTests {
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
