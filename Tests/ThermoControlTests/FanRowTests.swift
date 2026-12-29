import Testing

@testable import ThermoControlCore

struct FanRowTests {
    @Test func namesMatchFanLayout() {
        #expect(fan(index: 0).panelName(fanCount: 1) == "Fan")
        #expect((0..<2).map { fan(index: $0).panelName(fanCount: 2) } == ["Left", "Right"])
        #expect((0..<3).map { fan(index: $0).panelName(fanCount: 3) } == ["Fan 1", "Fan 2", "Fan 3"])
    }

    @Test func percentUsesEachFansOwnMaximum() {
        #expect(fan(index: 0, actual: 3000, max: 6000).percentOfMaxRPM == 50)
        #expect(fan(index: 1, actual: 3000, max: 5500).percentOfMaxRPM == 55)
        #expect(fan(index: 0, actual: 0, max: 6000).percentOfMaxRPM == 0)
        #expect(fan(index: 0, actual: 3000, max: 0).percentOfMaxRPM == nil)
    }

    private func fan(index: Int, actual: Int = 0, max: Int = 6000) -> ThermalStatus.FanStatus {
        ThermalStatus.FanStatus(index: index, actualRPM: actual, targetRPM: 0,
                                minRPM: 1200, maxRPM: max, mode: "auto")
    }
}
