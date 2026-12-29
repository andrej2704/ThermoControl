public enum MenuBarDisplayMode: String, CaseIterable {
    case temperature
    case fanRPM
    case both

    public init(persistedValue: String?) {
        self = persistedValue.flatMap(Self.init(rawValue:)) ?? .temperature
    }

    public var showsTemperature: Bool { self != .fanRPM }
    public var showsFanRPM: Bool { self != .temperature }
}

public struct MenuBarFields: Equatable {
    public let temperature: Int?
    public let rpm: Int?
    public let text: String

    public init(mode: MenuBarDisplayMode, temperature: Int?, fahrenheit: Bool,
                fans: [ThermalStatus.FanStatus]) {
        self.temperature = mode.showsTemperature ? temperature : nil
        if mode.showsFanRPM, !fans.isEmpty {
            let total = fans.reduce(0.0) { $0 + Double($1.actualRPM) }
            rpm = Int((total / Double(fans.count)).rounded())
        } else {
            rpm = nil
        }

        var columns: [String] = []
        if mode.showsFanRPM {
            let maximum = fans.map(\.maxRPM).max() ?? 0
            let digits = max(4, String(maximum).count)
            columns.append(Self.pad(rpm.map(String.init), to: digits))
        }
        if mode.showsTemperature {
            columns.append(Self.pad(self.temperature.map { "\($0)°" }, to: fahrenheit ? 5 : 4))
        }
        text = columns.joined(separator: " ")
    }

    private static func pad(_ value: String?, to width: Int) -> String {
        let text = value ?? ""
        return String(repeating: " ", count: max(0, width - text.count)) + text
    }
}
