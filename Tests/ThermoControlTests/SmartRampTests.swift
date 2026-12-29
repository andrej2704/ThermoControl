import Testing
@testable import ThermoControlCore

struct SmartRampTests {
    @Test func engagesAtMinimumAndScalesLaterRampToWriteCadence() {
        var ramp = SmartRamp()
        let initial = ramp.next(now: 0, previous: 0, target: 1, minimum: 0.25,
                                upPerSecond: 0.5, downPerSecond: 0.25)
        let tooSoon = ramp.next(now: 0.49, previous: 0.25, target: 1, minimum: 0.25,
                                upPerSecond: 0.5, downPerSecond: 0.25)
        let next = ramp.next(now: 0.5, previous: 0.25, target: 1, minimum: 0.25,
                             upPerSecond: 0.5, downPerSecond: 0.25)
        #expect(initial == 0.25)
        #expect(tooSoon == nil)
        #expect(next == 0.5)
    }

    @Test func cooldownDoesNotRequestBelowMinimumOrRewriteMinimum() {
        var ramp = SmartRamp()
        let down = ramp.next(now: 10, previous: 0.375, target: 0, minimum: 0.25,
                             upPerSecond: 0.5, downPerSecond: 0.5)
        let settled = ramp.next(now: 10.5, previous: 0.25, target: 0, minimum: 0.25,
                                 upPerSecond: 0.5, downPerSecond: 0.5)
        #expect(down == 0.25)
        #expect(settled == nil)
    }
}
