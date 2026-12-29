import Foundation

public struct FanInsight: Equatable {
    public let targetFraction: Float?
    public let temperatureRate: Float?

    public init(targetFraction: Float? = nil, temperatureRate: Float? = nil) {
        self.targetFraction = targetFraction
        self.temperatureRate = temperatureRate
    }

    public func explanation(state: MonitorState, handsOff: Bool, hold: DaemonHoldState?,
                            peaks: ThermalPeaks, fahrenheit: Bool) -> String? {
        let temperature = peaks.driving.map {
            let degrees = fahrenheit ? $0.value * 9 / 5 + 32 : $0.value
            return "\($0.label) \(Int(degrees))°\(fahrenheit ? "F" : "C")"
        }

        if hold?.safetySuspended == true || (hold == nil && state == .safetyOverride) {
            return "Safety floor: fans at max" + (temperature.map { " (\($0))" } ?? "")
        }
        if let hold {
            let parts = (hold.command ?? "").split(separator: " ")
            let prefix = "Held from Terminal: "
            switch parts.first {
            case "max": return prefix + "max"
            case "set" where parts.count == 2: return prefix + "\(parts[1]) RPM"
            case "setfan" where parts.count == 3: return prefix + "fan \(parts[1]) at \(parts[2]) RPM"
            default: return prefix + "manual"
            }
        }
        guard !handsOff, case .active = state, let targetFraction, targetFraction.isFinite else { return nil }
        let percentage = Int((min(max(targetFraction, 0), 1) * 100).rounded())
        let trend = (temperatureRate ?? 0) >= 0.1 ? " rising"
            : (temperatureRate ?? 0) <= -0.1 ? " falling" : ""
        return "Fans \(percentage)%" + (temperature.map { " · \($0)\(trend)" } ?? "")
    }
}

public struct ThermalPeaks: Equatable {
    public let cpu: Float?
    public let gpu: Float?

    public init(temperatures: [String: Float]) {
        var cpu: Float?
        var gpu: Float?
        for (key, value) in temperatures where value.isFinite {
            if key.hasPrefix("TC") || key.hasPrefix("Tp") {
                cpu = max(cpu ?? value, value)
            } else if key.hasPrefix("TG") || key.hasPrefix("Tg") {
                gpu = max(gpu ?? value, value)
            }
        }
        self.cpu = cpu
        self.gpu = gpu
    }

    var safetyPeak: Float { max(cpu ?? 0, gpu ?? 0) }

    var driving: (label: String, value: Float)? {
        if let cpu, cpu >= (gpu ?? cpu), cpu > 0 { return ("CPU", cpu) }
        if let gpu, gpu > 0 { return ("GPU", gpu) }
        return nil
    }
}
