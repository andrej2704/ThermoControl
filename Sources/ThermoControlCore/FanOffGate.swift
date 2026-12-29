import Foundation

struct FanOffGate {
    private var coldSince: TimeInterval?
    private var lastSample: TimeInterval?

    mutating func shouldRelease(temp: Float, stopTemp: Float, now: TimeInterval) -> Bool {
        guard temp.isFinite, temp > 0, temp <= stopTemp else {
            self = Self()
            return false
        }
        // A stall or missing sample is not evidence that the machine stayed cold.
        if lastSample.map({ now - $0 > 0.5 }) ?? true { coldSince = now }
        lastSample = now
        guard let coldSince, now - coldSince >= 5 else { return false }
        self = Self()
        return true
    }
}
