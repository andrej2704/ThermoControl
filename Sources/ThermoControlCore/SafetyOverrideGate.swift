struct SafetyOverrideGate {
    private var hotTicks = 0

    mutating func shouldOverride(peakTemp: Float, alreadyActive: Bool) -> Bool {
        let threshold = FanProfile.safetyTempThreshold
        if alreadyActive {
            resetPendingTicks()
            return peakTemp >= threshold - FanProfile.hysteresisDegrees
        }
        if peakTemp < threshold {
            resetPendingTicks()
            return false
        }
        hotTicks += 1
        if hotTicks < 3 { return false }
        resetPendingTicks()
        return true
    }

    mutating func resetPendingTicks() {
        hotTicks = 0
    }
}
