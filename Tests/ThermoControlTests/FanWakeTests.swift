import Foundation
import Testing
@testable import ThermoControlCore

struct FanWakeTests {
    @Test func delayedWakeReplayNeverRestoresReleasedReplacedOrSupervisedHold() {
        let command = "set 3000"
        let replaced: [HoldState] = [.none, .unsupervised(command: "max"),
                                     .supervised(command: command, lastBeat: Date())]
        for hold in replaced {
            #expect(hold.wakeReplay(capturedCLICommand: command, safetySuspended: false) == nil)
        }
        let held = HoldState.unsupervised(command: command)
        #expect(held.wakeReplay(capturedCLICommand: command, safetySuspended: false) == command)
        #expect(held.wakeReplay(capturedCLICommand: command, safetySuspended: true) == "max")
    }
}
