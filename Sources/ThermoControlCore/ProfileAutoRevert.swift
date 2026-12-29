public enum AutoRevertDelay: Int, CaseIterable {
    case off = 0
    case fifteenMinutes = 15
    case thirtyMinutes = 30
    case sixtyMinutes = 60

    public init(persistedMinutes: Int) {
        self = Self(rawValue: persistedMinutes) ?? .off
    }

    public func deadline(for profile: FanProfile, from now: ContinuousClock.Instant) -> ContinuousClock.Instant? {
        guard self != .off, !profile.curve.handsOff else { return nil }
        return now + .seconds(rawValue * 60)
    }
}
