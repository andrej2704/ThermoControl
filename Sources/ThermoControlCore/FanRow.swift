extension ThermalStatus.FanStatus {
    public func panelName(fanCount: Int) -> String {
        switch fanCount {
        case 1: return "Fan"
        case 2: return index == 0 ? "Left" : "Right"
        default: return "Fan \(index + 1)"
        }
    }

    public var percentOfMaxRPM: Int? {
        guard maxRPM > 0, actualRPM >= 0 else { return nil }
        return Int((100 * Double(actualRPM) / Double(maxRPM)).rounded())
    }
}
