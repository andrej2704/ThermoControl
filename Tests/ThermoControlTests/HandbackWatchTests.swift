import Testing
@testable import ThermoControlCore

struct HandbackWatchTests {
    @Test func checksImmediatelyAndAfterAnAutoReadingUntilWallClockBudgetExpires() {
        var watch = HandbackWatch(now: 100)
        let actions = [100.0, 100.9, 101, 109.9, 110, 150].map { watch.poll(now: $0) }
        #expect(actions == [.check, .wait, .check, .check, .expired, .expired])
    }

    @Test func automaticReleaseUsesDistinctWireVerb() {
        #expect(DaemonRequest(.releaseAppHold, oneshot: true) == DaemonRequest(verb: .releaseAppHold))
        #expect(DaemonRequest(.resetAuto, oneshot: false) == DaemonRequest(verb: .auto))
    }
}
