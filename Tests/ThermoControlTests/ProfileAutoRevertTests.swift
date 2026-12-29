import Testing
@testable import ThermoControlCore

struct ProfileAutoRevertTests {
    @Test(arguments: [15, 30, 60])
    func selectingATimedProfileStartsAFreshDeadline(minutes: Int) {
        let delay = AutoRevertDelay(persistedMinutes: minutes)
        let first = ContinuousClock.now
        let next = first + .seconds(300)
        #expect(delay.deadline(for: .balanced, from: first) == first + .seconds(minutes * 60))
        #expect(delay.deadline(for: .smart, from: next) == next + .seconds(minutes * 60))
        #expect(delay.deadline(for: .silent, from: next) == nil)
    }

    @Test func offAndInvalidSavedValuesDoNotArmTheTimer() {
        for minutes in [0, -1, 16, Int.max] {
            #expect(AutoRevertDelay(persistedMinutes: minutes).deadline(for: .max, from: .now) == nil)
        }
    }
}
