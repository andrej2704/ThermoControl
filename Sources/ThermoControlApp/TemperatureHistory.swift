import ThermoControlCore

struct TemperatureHistory {
    private static let windowSeconds = 600
    private static let intervalSeconds = 5
    private static let capacity = windowSeconds / intervalSeconds + 1
    static let gapFraction = Double(2 * intervalSeconds) / Double(windowSeconds)

    private struct Sample {
        let time: ContinuousClock.Instant
        let peaks: ThermalPeaks
    }

    private var samples: [Sample?] = Array(repeating: nil, count: Self.capacity)
    private var next = 0
    private var lastSample: ContinuousClock.Instant?

    mutating func record(_ peaks: ThermalPeaks, at time: ContinuousClock.Instant) -> Snapshot? {
        if let lastSample, time - lastSample < .seconds(Self.intervalSeconds) { return nil }
        lastSample = time
        samples[next] = Sample(time: time, peaks: peaks)
        next = (next + 1) % Self.capacity

        var cpu = Series()
        var gpu = Series()
        for offset in samples.indices {
            guard let sample = samples[(next + offset) % Self.capacity],
                  time - sample.time <= .seconds(Self.windowSeconds) else { continue }
            let age = (time - sample.time).components
            let seconds = Double(age.seconds) + Double(age.attoseconds) / 1e18
            let x = 1 - seconds / Double(Self.windowSeconds)
            cpu.append(sample.peaks.cpu, x: x)
            gpu.append(sample.peaks.gpu, x: x)
        }
        return Snapshot(cpu: cpu, gpu: gpu)
    }

    struct Snapshot: Equatable {
        var cpu = Series()
        var gpu = Series()
    }

    struct Series: Equatable {
        struct Point: Equatable {
            let x: Double
            let value: Float?
        }

        private(set) var points: [Point] = []
        private(set) var range: ClosedRange<Float>?

        mutating func append(_ value: Float?, x: Double) {
            points.append(Point(x: x, value: value))
            if let value {
                range = min(range?.lowerBound ?? value, value)...max(range?.upperBound ?? value, value)
            }
        }
    }
}
