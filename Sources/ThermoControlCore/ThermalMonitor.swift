//
//  ThermalMonitor.swift
//  ThermoControl
//
//  Polling engine that reads temperatures and applies fan profiles.
//
//  Dual-cadence design:
//  - Thermal tick (100ms): read temps, calculate curve, apply ramp governor, write fan speed
//  - Monitor tick (2s): process capture, anomaly detection, history logging
//

import Darwin
import Foundation

// MARK: - Fan Commands

public enum FanCommand: Equatable {
    case setMax
    case setRPM(Float)
    case setFan(index: Int, rpm: Float)
    case resetAuto
    case releaseAppHold

    /// A hold keeps fans at a manual setting (so an unsupervised one-shot could
    /// be reverted by the watchdog); resetAuto hands control back and isn't held.
    public var isHold: Bool {
        switch self {
        case .setMax, .setRPM, .setFan: return true
        case .resetAuto, .releaseAppHold: return false
        }
    }

    /// Per-fan commands need the 0.1.5 `setfan` socket verb; older daemons
    /// reject them, so the router must version-gate and fall back to direct SMC.
    public var isPerFan: Bool {
        if case .setFan = self { return true }
        return false
    }
}

// MARK: - Monitor State

public enum MonitorState: Equatable {
    case idle
    case active(profileName: String)
    case safetyOverride
}

// MARK: - Thermal Monitor

public final class ThermalMonitor {
    private let fanControl: FanControl
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "com.thermocontrol.monitor")

    public private(set) var activeProfile: FanProfile
    public private(set) var state: MonitorState = .idle
    public private(set) var latestStatus: ThermalStatus?

    // MARK: - Tick Timing

    /// Thermal tick interval in seconds. Fan control runs at this rate.
    private let tickInterval: Float

    /// Monitor cadence: process capture + anomaly detection every N thermal ticks.
    /// At 100ms thermal tick, 20 × 0.1s = 2 seconds.
    private static let monitorCadence = 20

    private var statusPushGate = StatusPushGate()

    private var tickCounter = 0
    private var fanLimits: (min: Float, max: Float)?
    private var statusReadFailed = false

    // MARK: - Fan State

    private var lastAppliedRPMPercent: Float = 0
    private var safetyOverride = SafetyOverrideGate()
    private var fansCurrentlyRunning = false
    private var sustainedAboveCount = 0
    private var fanOffGate = FanOffGate()
    private var coldReleaseRequested = false
    private var handbackWatch: HandbackWatch?
    private var handbackConfirmed = false

    // MARK: - Smart Profile State

    private var tempHistory: [Float] = []
    private var smartRamp = SmartRamp()

    // MARK: - Anomaly Detection

    /// Two-tier spike/drop detector (2s and 30s windows) with a 60s report
    /// cooldown — P-core peaks oscillate ±5°C at normal load, and a
    /// cooldown-less detector logs an event every few seconds all day.
    /// See AnomalyGate.
    private var anomalyGate = AnomalyGate()
    private var isCalibrating = false

    // MARK: - Process Buffer

    /// Rolling buffer — captures what was running BEFORE a spike.
    /// 15 snapshots × 2 seconds = 30 seconds of pre-spike history.
    private var processBuffer: [(timestamp: String, processes: String)] = []
    private let isoFormatter = ISO8601DateFormatter()

    /// Call this to suppress anomaly logging during calibration
    public func setCalibrating(_ value: Bool) {
        queue.async { self.isCalibrating = value }
    }
    private var calibration: CalibrationData? = {
        guard let data = CalibrationData.load() else { return nil }
        if let error = data.validationError {
            TFLogger.shared.error("Calibration data rejected: \(error)")
            return nil
        }
        return data
    }()

    /// Called with updated status every second or immediately on a profile/state transition.
    public var onUpdate: ((ThermalStatus, FanProfile, MonitorState, FanInsight) -> Void)?
    /// Called when a fan command needs to be executed (may require privilege)
    public var onFanCommand: ((FanCommand) throws -> Void)?

    public init(fanControl: FanControl, profile: FanProfile = .silent) {
        self.fanControl = fanControl
        self.activeProfile = profile
        self.tickInterval = 0.1
    }

    // MARK: - Lifecycle

    public func start(interval: TimeInterval = 0.1) {
        stop()
        queue.async { [self] in fanControl.enableKeyInventoryCaching() }

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: interval)
        timer.setEventHandler { [weak self] in
            self?.tick()
        }
        timer.resume()
        self.timer = timer
    }

    public func stop() {
        timer?.cancel()
        timer = nil
    }

    /// Rebuild the connection's sensor inventory after wake without racing reads.
    public func invalidateHardwareInventory() {
        queue.async { [self] in
            fanControl.invalidateSMCKeyInventory()
            fanLimits = nil
            statusPushGate = StatusPushGate()
            safetyOverride.resetPendingTicks()
            fanOffGate = FanOffGate()
            tempHistory.removeAll()
            smartRamp = SmartRamp()
            lastAppliedRPMPercent = 0
        }
    }

    /// Update the active profile.
    public func switchProfile(_ profile: FanProfile, confirmHandback: Bool = false,
                              reassertSafetyOverride: Bool = false) {
        queue.async { [self] in
            activeProfile = profile
            if state != .safetyOverride {
                lastAppliedRPMPercent = 0
                fansCurrentlyRunning = false
                state = .idle
            } else if confirmHandback || reassertSafetyOverride {
                // Handback or CLI takeover clears the old hold, not the hot episode.
                lastAppliedRPMPercent = 0
            }
            sustainedAboveCount = 0
            fanOffGate = FanOffGate()
            coldReleaseRequested = false
            tickCounter = 0
            handbackWatch = profile.curve.handsOff && confirmHandback
                ? HandbackWatch(now: ProcessInfo.processInfo.systemUptime) : nil
            handbackConfirmed = false

            if profile.id == "smart" {
                // Reset Smart state and reload calibration data
                tempHistory.removeAll()
                smartRamp = SmartRamp()
                let loaded = CalibrationData.load()
                if let error = loaded?.validationError {
                    TFLogger.shared.error("Calibration data rejected on reload: \(error)")
                    calibration = nil
                } else {
                    calibration = loaded
                }
            }
        }
    }

    // MARK: - Polling

    private func tick() {
        if activeProfile.curve.handsOff,
           handbackWatch?.isExpired(now: ProcessInfo.processInfo.systemUptime) == true {
            endHandbackWatch()
        }
        let temperatures = fanControl.readTemperatures(FanControl.safetyTempKeys)
        let maxTemp = ThermalPeaks(temperatures: temperatures).safetyPeak
        let monitorDue = tickCounter % Self.monitorCadence == 0
        let now = ProcessInfo.processInfo.systemUptime
        let snapshotDue = monitorDue || statusPushGate.isDue(now: now, profileID: activeProfile.id, state: state)
        let snapshot = snapshotDue ? readStatus(temperatures) : nil
        defer { tickCounter += 1 }

        // Monitor cadence: process capture + anomaly detection (every 2 seconds)
        if monitorDue, let status = snapshot {
            monitorTick(status: status, maxTemp: maxTemp)
        }

        let wasOverridden = state == .safetyOverride
        if safetyOverride.shouldOverride(peakTemp: maxTemp, alreadyActive: wasOverridden) {
            if !wasOverridden || lastAppliedRPMPercent == 0 {
                fanOffGate = FanOffGate()
                coldReleaseRequested = false
                handbackWatch = nil
                applyCommand(.setMax)
                state = .safetyOverride
                fansCurrentlyRunning = true
                lastAppliedRPMPercent = 1.0
                if !wasOverridden {
                    TFLogger.shared.safety("Override triggered: \(String(format: "%.1f", maxTemp))°C — fans maxed")
                }
            }
            publishStatusIfNeeded(snapshot, attempted: snapshotDue, temperatures: temperatures)
            return
        }

        if wasOverridden { state = .idle }

        // Sustained trigger: track consecutive ticks above start threshold.
        // Per-profile duration — converted to tick count at runtime.
        let startThreshold = activeProfile.curve.startTemp
        if maxTemp >= startThreshold {
            sustainedAboveCount += 1
        } else {
            sustainedAboveCount = 0
        }

        // Profile-specific logic
        if activeProfile.id == "smart" {
            tickSmart(peakTemp: maxTemp)
        } else {
            tickCurve(peakTemp: maxTemp)
        }

        publishStatusIfNeeded(snapshot, attempted: snapshotDue, temperatures: temperatures)
    }

    // MARK: - Monitor Cadence (every 2 seconds)

    /// Heavy operations: process capture + anomaly detection.
    /// Runs at 2-second intervals to avoid sysctl overhead at 100ms.
    private func monitorTick(status: ThermalStatus, maxTemp: Float) {
        // Rolling process buffer — always capturing, like a security camera
        let currentProcs = captureTopProcesses()
        let ts = isoFormatter.string(from: Date())
        processBuffer.append((timestamp: ts, processes: currentProcs))
        if processBuffer.count > 15 { processBuffer.removeFirst() }

        // Anomaly detection: two tiers (Tier 1: >5°C between 2s readings;
        // Tier 2: >10°C over 30s), decided by the pure AnomalyGate, both
        // rate-limited by its 60s report cooldown. The gate is fed EVERY
        // sample — the history stays warm even while calibration suppresses
        // reporting — so the first post-calibration sample compares against
        // a fresh reading, not a stale pre-calibration one.
        let anomalyEvent = anomalyGate.evaluate(temp: maxTemp, at: ProcessInfo.processInfo.systemUptime,
                                                reportingEnabled: !isCalibrating)
        if !isCalibrating {
            func report(_ tier: String, _ window: String, from: Float, to: Float) {
                let delta = to - from
                let direction = delta > 0 ? "spike" : "drop"
                let fan0 = status.fans.first
                TFLogger.shared.info(
                    "\(tier) \(direction): \(String(format: "%.1f", from))→\(String(format: "%.1f", to))°C " +
                    "(\(String(format: "%+.1f", delta))°C in \(window)) | " +
                    "Fan0: \(fan0?.actualRPM ?? 0) RPM (\(fan0?.mode ?? "?")) | " +
                    "Profile: \(activeProfile.name)"
                )
            }

            switch anomalyEvent {
            case .instant(let from, let to):
                report("Instant", "2s", from: from, to: to)
                dumpProcessHistory()
            case .sustained(let from, let to):
                report("Sustained", "30s", from: from, to: to)
                dumpProcessHistory()
            case .none:
                break
            }
        }
    }

    /// Dump the rolling buffer on a reported event — shows what was running
    /// BEFORE it. Consecutive identical snapshots collapse to one line: an
    /// idle stretch used to cost 15 "  ts: idle" lines per event, which at
    /// one event every few seconds swamped the daily log (~200k lines/day).
    private func dumpProcessHistory() {
        TFLogger.shared.info("Pre-spike process history (last \(processBuffer.count * 2)s):")
        var idx = 0
        while idx < processBuffer.count {
            let entry = processBuffer[idx]
            var run = 1
            while idx + run < processBuffer.count, processBuffer[idx + run].processes == entry.processes {
                run += 1
            }
            if run == 1 {
                TFLogger.shared.info("  \(entry.timestamp): \(entry.processes)")
            } else {
                let last = processBuffer[idx + run - 1].timestamp
                TFLogger.shared.info("  \(entry.timestamp) → \(last): \(entry.processes) (×\(run))")
            }
            idx += run
        }
    }

    // MARK: - Smart Profile

    private func tickSmart(peakTemp: Float) {
        let curve = activeProfile.curve
        // Sample temperature history at monitor cadence (2s) for stable rate-of-change
        if tickCounter % Self.monitorCadence == 0 {
            tempHistory.append(peakTemp)
            if tempHistory.count > 4 { tempHistory.removeFirst() }
        }

        guard let (minRPM, maxRPM) = fanLimits, minRPM > 0 else { return }
        let minPct = minRPM / maxRPM

        let isReleasing = releaseAfterSustainedCold(peakTemp, stopTemp: curve.stopTemp)
        guard peakTemp > 0, !isReleasing else { return }

        // Below floor and fans not running: stay off
        if peakTemp < curve.startTemp && !fansCurrentlyRunning {
            return
        }

        // Sustained trigger: per-profile duration
        let sustainedTicksNeeded = Int(curve.sustainedTriggerSec / tickInterval)
        if !fansCurrentlyRunning && sustainedAboveCount < sustainedTicksNeeded {
            if sustainedAboveCount == 1 {
                TFLogger.shared.fan("Sustained trigger: \(String(format: "%.1f", peakTemp))°C — waiting (\(sustainedAboveCount)/\(sustainedTicksNeeded)) [Smart]")
            }
            return
        }

        let rate = rateOfChange()
        var targetPct: Float

        if peakTemp < curve.startTemp {
            targetPct = minPct
        } else if let cal = calibration, let calPct = cal.fanPercentForTemp(peakTemp) {
            // Calibrated: use machine-specific temp→fan lookup
            targetPct = calPct

            if rate > 0 {
                // Rising: boost proportionally to rate and proximity to ceiling
                let urgency = min(max((peakTemp - curve.startTemp) / (curve.ceilingTemp - curve.startTemp), 0), 1)
                targetPct = min(targetPct + rate * 0.15 * (1 + urgency), 1.0)
            }
        } else {
            // Uncalibrated: S-curve (matches profile curveShape)
            let range = curve.ceilingTemp - curve.startTemp
            let position = min(max((peakTemp - curve.startTemp) / range, 0), 1)
            targetPct = position * position * (3 - 2 * position)

            if rate > 0 {
                targetPct = min(targetPct + rate * 0.2, 1.0)
            }
        }

        if peakTemp > curve.ceilingTemp {
            targetPct = 1.0
        }

        if let step = smartRamp.next(now: ProcessInfo.processInfo.systemUptime,
                                     previous: lastAppliedRPMPercent, target: targetPct, minimum: minPct,
                                     upPerSecond: curve.rampUpPerSec,
                                     downPerSecond: curve.rampDownPerSec) {
            let targetRPM = max(maxRPM * step, minRPM)
            applyCommand(.setRPM(targetRPM))

            if !fansCurrentlyRunning {
                TFLogger.shared.fan("Smart fans on: \(Int(targetRPM)) RPM at \(String(format: "%.1f", peakTemp))°C")
            }

            lastAppliedRPMPercent = step
            fansCurrentlyRunning = true
            state = .active(profileName: "Smart")
        } else if fansCurrentlyRunning {
            state = .active(profileName: "Smart")
        }
    }

    /// Temperature rate of change in °C per second (smoothed over history).
    /// History is sampled at monitor cadence (2s), so this covers ~8 seconds.
    private func rateOfChange() -> Float {
        guard tempHistory.count >= 2 else { return 0 }
        let oldest = tempHistory.first!
        let newest = tempHistory.last!
        // tempHistory sampled at monitor cadence (2s intervals)
        let seconds = Float(tempHistory.count - 1) * Float(Self.monitorCadence) * tickInterval
        return (newest - oldest) / seconds
    }

    // MARK: - Curve-Based Profiles

    private func tickCurve(peakTemp: Float) {
        let curve = activeProfile.curve

        if curve.handsOff {
            if fansCurrentlyRunning {
                guard peakTemp > 0 else { return }
                handbackWatch = HandbackWatch(now: ProcessInfo.processInfo.systemUptime)
                handbackConfirmed = false
                fansCurrentlyRunning = false
                lastAppliedRPMPercent = 0
                state = .idle
            }
            confirmHandback()
            return
        }

        let isReleasing = releaseAfterSustainedCold(peakTemp, stopTemp: curve.stopTemp)
        guard peakTemp > 0, !isReleasing else { return }
        let target = curve.targetPercent(at: peakTemp, fansCurrentlyRunning: fansCurrentlyRunning)
        guard let rawTarget = target ?? (fansCurrentlyRunning ? 0.001 : nil) else { return }
        guard let (minRPM, maxRPM) = fanLimits else { return }

        // Sustained trigger: per-profile duration.
        // Converted to tick count at runtime based on tick interval.
        let sustainedTicksNeeded = Int(curve.sustainedTriggerSec / tickInterval)
        if !fansCurrentlyRunning && sustainedAboveCount < sustainedTicksNeeded {
            if sustainedAboveCount == 1 {
                TFLogger.shared.fan("Sustained trigger: \(String(format: "%.1f", peakTemp))°C — waiting (\(sustainedAboveCount)/\(sustainedTicksNeeded)) [\(activeProfile.name)]")
            }
            return
        }

        // 0.001 signals "keep at minimum" (hysteresis band)
        var targetPct = rawTarget <= 0.001 ? minRPM / maxRPM : rawTarget

        // Clamp to valid range
        targetPct = min(max(targetPct, minRPM / maxRPM), curve.maxRPMPercent)

        // Ramp governors — per-profile rates, per-tick amounts
        let rampUp = curve.rampUpPerSec * tickInterval
        let rampDown = curve.rampDownPerSec * tickInterval

        if targetPct > lastAppliedRPMPercent {
            if !curve.instantEngage {
                // Governed ramp-up
                targetPct = min(targetPct, lastAppliedRPMPercent + rampUp)
            }
            // instantEngage: skip governor, jump directly to target
        } else if targetPct < lastAppliedRPMPercent {
            // Ramp-down governor always applies (even for instantEngage profiles)
            targetPct = max(targetPct, lastAppliedRPMPercent - rampDown)
        }

        // Apply if changed meaningfully (threshold scaled for 100ms ticks)
        if abs(targetPct - lastAppliedRPMPercent) > 0.002 {
            let targetRPM = max(maxRPM * targetPct, minRPM)
            applyCommand(.setRPM(targetRPM))

            if !fansCurrentlyRunning {
                TFLogger.shared.fan("Fans on: \(Int(targetRPM)) RPM at \(String(format: "%.1f", peakTemp))°C [\(activeProfile.name)]")
            }

            lastAppliedRPMPercent = targetPct
            fansCurrentlyRunning = true
            state = .active(profileName: activeProfile.name)
        } else if fansCurrentlyRunning {
            state = .active(profileName: activeProfile.name)
        }
    }

    // MARK: - Process Capture

    /// Capture top 5 processes by CPU for anomaly logging
    private func captureTopProcesses() -> String {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return "unavailable" }

        let count = size / MemoryLayout<kinfo_proc>.stride
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: count)
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return "unavailable" }

        let actualCount = size / MemoryLayout<kinfo_proc>.stride
        var results: [(name: String, cpu: Double)] = []

        for i in 0..<actualCount {
            let proc = procs[i]
            let pid = proc.kp_proc.p_pid
            guard pid > 0 else { continue }

            let name = withUnsafePointer(to: proc.kp_proc.p_comm) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN)) {
                    String(cString: $0)
                }
            }

            guard !name.isEmpty, name != "kernel_task" else { continue }
            let cpuPct = Double(proc.kp_proc.p_pctcpu) / 100.0
            if cpuPct > 0.1 {
                results.append((name, cpuPct))
            }
        }

        let top5 = results.sorted { $0.cpu > $1.cpu }.prefix(5)
        if top5.isEmpty { return "idle" }
        return top5.map { "\($0.name)(\(String(format: "%.1f", $0.cpu))%)" }.joined(separator: ", ")
    }

    // MARK: - Helpers

    private func readStatus(_ temperatures: [String: Float]) -> ThermalStatus? {
        do {
            let status = try fanControl.status(safetyTemperatures: temperatures)
            statusReadFailed = false
            latestStatus = status
            if fanLimits == nil {
                let minRPM = Float(status.fans.first?.minRPM ?? 2317)
                let maxRPM = Float(status.fans.first?.maxRPM ?? 7826)
                if maxRPM > 0, minRPM <= maxRPM { fanLimits = (minRPM, maxRPM) }
            }
            return status
        } catch {
            if !statusReadFailed {
                TFLogger.shared.error("Could not read thermal status: \(error)")
                statusReadFailed = true
            }
            return nil
        }
    }

    private func publishStatusIfNeeded(_ snapshot: ThermalStatus?, attempted: Bool, temperatures: [String: Float]) {
        if statusPushGate.shouldPush(now: ProcessInfo.processInfo.systemUptime, profileID: activeProfile.id, state: state),
           let status = attempted ? snapshot : readStatus(temperatures) {
            let fan = status.fans.first
            let maxRPM = Float(fan?.maxRPM ?? 7826)
            let minRPM = Float(fan?.minRPM ?? 2317)
            let target = fansCurrentlyRunning && maxRPM > 0
                ? max(lastAppliedRPMPercent, minRPM / maxRPM) : nil
            let rate = activeProfile.id == FanProfile.smart.id && tempHistory.count >= 2
                ? rateOfChange() : nil
            onUpdate?(status, activeProfile, state, FanInsight(targetFraction: target, temperatureRate: rate))
        }
    }

    private func releaseAfterSustainedCold(_ temp: Float, stopTemp: Float) -> Bool {
        guard fansCurrentlyRunning else { return false }
        let due = fanOffGate.shouldRelease(temp: temp, stopTemp: stopTemp,
                                           now: ProcessInfo.processInfo.systemUptime)
        if temp > stopTemp, coldReleaseRequested {
            // A queued release may already have landed. Reassert the warm target.
            coldReleaseRequested = false
            lastAppliedRPMPercent = 0
        }
        guard due else { return coldReleaseRequested }
        if coldReleaseRequested {
            do {
                if try !fanControl.manualControlEngaged() {
                    fansCurrentlyRunning = false
                    lastAppliedRPMPercent = 0
                    coldReleaseRequested = false
                    state = .idle
                    TFLogger.shared.fan("Apple fan control confirmed after cooldown [\(activeProfile.name)]")
                    return true
                }
            } catch {
                TFLogger.shared.error("Could not confirm fan control after cooldown: \(error)")
            }
        }
        coldReleaseRequested = true
        applyCommand(.releaseAppHold)
        return true
    }

    private func endHandbackWatch() {
        if !handbackConfirmed {
            TFLogger.shared.error("Could not confirm Apple fan control within the handback window")
        }
        handbackWatch = nil
    }

    private func confirmHandback() {
        switch handbackWatch?.poll(now: ProcessInfo.processInfo.systemUptime) {
        case .check:
            do {
                handbackConfirmed = try !fanControl.manualControlEngaged()
                if !handbackConfirmed { applyCommand(.releaseAppHold) }
            } catch {
                handbackConfirmed = false
                TFLogger.shared.error("Unable to read fan modes during Apple Default handback: \(error)")
            }
        case .expired: endHandbackWatch()
        case .wait, nil: break
        }
    }

    private func applyCommand(_ command: FanCommand) {
        do {
            try onFanCommand?(command)
        } catch {
            TFLogger.shared.error("Fan command failed: \(command) — \(error)")
        }
    }

}
