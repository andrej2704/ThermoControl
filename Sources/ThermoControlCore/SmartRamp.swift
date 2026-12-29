import Foundation

struct SmartRamp {
    private var lastStep: TimeInterval?

    mutating func next(now: TimeInterval, previous: Float, target: Float, minimum: Float,
                       upPerSecond: Float, downPerSecond: Float) -> Float? {
        let interval: TimeInterval = 0.5
        if let lastStep, now - lastStep < interval { return nil }
        lastStep = now

        if previous == 0 { return target > 0 ? minimum : nil }
        let target = max(minimum, min(target, 1))
        let limit = Float(interval) * (target > previous ? upPerSecond : downPerSecond)
        let step = max(minimum, previous + min(max(target - previous, -limit), limit))
        return abs(step - previous) > 0.002 ? step : nil
    }
}
