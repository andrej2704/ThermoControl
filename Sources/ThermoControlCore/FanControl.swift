//
//  FanControl.swift
//  ThermoControl
//
//  Core fan control operations: unlock, set speed, reset, status, discover.
//

import Foundation

// MARK: - Types

public enum ThermoControlError: Error, CustomStringConvertible {
    case smcConnectionFailed
    case unlockFailed(String)
    case readFailed(String)
    case writeFailed(String)
    case handbackUnconfirmed
    case rpmOutOfRange(requested: Float, min: Float, max: Float)

    public var description: String {
        switch self {
        case .smcConnectionFailed:
            return "Failed to connect to AppleSMC. Is this a Mac with SMC?"
        case .unlockFailed(let detail):
            return "Fan unlock failed: \(detail)"
        case .readFailed(let key):
            return "Failed to read SMC key: \(key)"
        case .writeFailed(let key):
            return "Failed to write SMC key: \(key). Run with sudo."
        case .handbackUnconfirmed:
            return "SMC still reports manual fan control after reset."
        case .rpmOutOfRange(let req, let min, let max):
            return "RPM \(Int(req)) is out of range [\(Int(min))–\(Int(max))]"
        }
    }
}

public struct FanInfo {
    public let index: Int
    public let actualRPM: Float
    public let targetRPM: Float
    public let minRPM: Float
    public let maxRPM: Float
    public let mode: String
}

public struct ThermalStatus: Encodable, Equatable {
    public let fans: [FanStatus]
    public let temperatures: [String: Float]

    public struct FanStatus: Encodable, Equatable {
        public let index: Int
        public let actualRPM: Int
        public let targetRPM: Int
        public let minRPM: Int
        public let maxRPM: Int
        public let mode: String
    }
}

extension ThermalStatus {
    /// Peak of the CPU (`TC`/`Tp`) and GPU (`TG`/`Tg`) sensors — the temperature the
    /// thermal safety floor watches. Single source of truth so the client
    /// `ThermalMonitor` and the daemon's floor read the identical value; mirroring
    /// can't drift because it's the same code.
    public var safetyPeakTemp: Float {
        ThermalPeaks(temperatures: temperatures).safetyPeak
    }
}

public struct DiscoveredKey {
    public let key: String
    public let size: UInt32
    public let type: String
    public let bytes: [UInt8]
}

// MARK: - Fan Control

public final class FanControl {
    private let smc: SMCConnection
    /// Which mode key works on this hardware (detected at init)
    private let modeKeyTemplate: String
    /// Whether Ftst unlock is available (M1-M4) or not (M5+)
    private let hasFtst: Bool
    /// Where operational messages go. nil means TFLogger (a daily file for the app
    /// and the CLI as the user; the unified log when running as root). The daemon
    /// sets this so its lines carry the daemon's own prefix.
    var logSink: ((String) -> Void)?
    var debugLogSink: ((String) -> Void)?

    public init() throws {
        guard let connection = SMCConnection() else {
            throw ThermoControlError.smcConnectionFailed
        }
        self.smc = connection

        // Detect hardware: which mode key exists?
        // M5 Max uses F%dmd (lowercase), M1-M4 use F%dMd (uppercase)
        let lowerResult = smc.readKey(SMCFanKey.key(SMCFanKey.modeLower, fan: 0))
        if lowerResult.success {
            self.modeKeyTemplate = SMCFanKey.modeLower
        } else {
            self.modeKeyTemplate = SMCFanKey.modeUpper
        }

        // Check if Ftst exists (M1-M4 unlock mechanism)
        if let info = smc.getKeyInfo(SMCFanKey.forceTest), info.size > 0 {
            self.hasFtst = true
        } else {
            self.hasFtst = false
        }
    }

    /// Opt into per-connection inventory caching for repeated polling. Discovery
    /// is deferred to the next read; one-shot CLI callers retain their old path.
    public func enableKeyInventoryCaching() { smc.enableKeyInventoryCaching() }

    /// Invalidate discovery after wake, on the caller's serialized SMC queue.
    func invalidateSMCKeyInventory() { smc.invalidateKeyInventory() }

    // MARK: - Fan Count

    public func fanCount() throws -> Int {
        let result = smc.readKey(SMCFanKey.count)
        guard result.success, !result.bytes.isEmpty else {
            throw ThermoControlError.readFailed(SMCFanKey.count)
        }
        return Int(result.bytes[0])
    }

    // MARK: - Read Fan Info

    public func fanInfo(_ index: Int) throws -> FanInfo {
        let actual = readFanFloat(index, template: SMCFanKey.actual)
        let target = readFanFloat(index, template: SMCFanKey.target)
        let limits = fanLimits(index)
        let mode: String
        switch readFanMode(index) {
        case 0: mode = "auto"
        case 1: mode = "manual"
        case 3: mode = "system"
        case let value?: mode = "unknown(\(value))"
        case nil: mode = "unknown"
        }

        return FanInfo(
            index: index,
            actualRPM: actual,
            targetRPM: target,
            minRPM: limits.min,
            maxRPM: limits.max,
            mode: mode
        )
    }

    func fanLimits(_ index: Int) -> (min: Float, max: Float) {
        (readFanFloat(index, template: SMCFanKey.minimum),
         readFanFloat(index, template: SMCFanKey.maximum))
    }

    private func readFanMode(_ index: Int) -> UInt8? {
        let result = smc.readKey(SMCFanKey.key(modeKeyTemplate, fan: index))
        return result.success ? result.bytes.first : nil
    }

    // MARK: - Unlock

    /// Unlock fans for manual control.
    /// On M1-M4: writes Ftst=1, then polls until mode write succeeds.
    /// On M5+: Ftst doesn't exist, attempts direct mode write.
    private func unlockFans(count: Int) throws {
        if hasFtst {
            // M1-M4 path: Ftst unlock suppresses thermalmonitord
            guard smc.writeKey(SMCFanKey.forceTest, bytes: [1]) else {
                throw ThermoControlError.unlockFailed(
                    "Failed to write Ftst=1. Run with sudo."
                )
            }
            Thread.sleep(forTimeInterval: 0.5)
        }

        // Set each fan to manual mode
        for i in 0..<count {
            let modeKey = SMCFanKey.key(modeKeyTemplate, fan: i)
            let deadline = Date().addingTimeInterval(10.0)
            var success = false

            while Date() < deadline {
                if smc.writeKey(modeKey, bytes: [1]) {
                    success = true
                    break
                }
                Thread.sleep(forTimeInterval: 0.1)
            }

            if !success {
                throw ThermoControlError.unlockFailed(
                    "Timed out setting fan \(i) to manual mode. Run with sudo."
                )
            }
        }
    }

    /// Unlock a single fan for manual control
    private func unlockSingleFan(_ index: Int) throws {
        if hasFtst {
            guard smc.writeKey(SMCFanKey.forceTest, bytes: [1]) else {
                throw ThermoControlError.unlockFailed(
                    "Failed to write Ftst=1. Run with sudo."
                )
            }
            Thread.sleep(forTimeInterval: 0.5)
        }

        let modeKey = SMCFanKey.key(modeKeyTemplate, fan: index)
        let deadline = Date().addingTimeInterval(10.0)

        while Date() < deadline {
            if smc.writeKey(modeKey, bytes: [1]) {
                return
            }
            Thread.sleep(forTimeInterval: 0.1)
        }

        throw ThermoControlError.unlockFailed(
            "Timed out setting fan \(index) to manual mode. Run with sudo."
        )
    }

    // MARK: - Set Speed

    /// Set all fans to maximum RPM
    public func setMax() throws {
        let count = try fanCount()
        try unlockFans(count: count)

        for i in 0..<count {
            let info = try fanInfo(i)
            let maxRPM = info.maxRPM > 0 ? info.maxRPM : 7826

            let targetKey = SMCFanKey.key(SMCFanKey.target, fan: i)
            guard smc.writeKey(targetKey, bytes: floatToSMCBytes(maxRPM)) else {
                throw ThermoControlError.writeFailed(targetKey)
            }
            logDebug("Set fan \(i) to max (\(Int(maxRPM)) RPM)")
        }
    }

    /// Set a single fan to a specific RPM
    public func setSpeed(fan index: Int, rpm: Float) throws {
        let info = try fanInfo(index)

        // Safety: never below minimum
        if info.minRPM > 0 && rpm < info.minRPM {
            throw ThermoControlError.rpmOutOfRange(
                requested: rpm, min: info.minRPM, max: info.maxRPM
            )
        }

        // Safety: never above maximum
        if info.maxRPM > 0 && rpm > info.maxRPM {
            throw ThermoControlError.rpmOutOfRange(
                requested: rpm, min: info.minRPM, max: info.maxRPM
            )
        }

        if info.mode != "manual" {
            try unlockSingleFan(index)
        }

        let targetKey = SMCFanKey.key(SMCFanKey.target, fan: index)
        guard smc.writeKey(targetKey, bytes: floatToSMCBytes(rpm)) else {
            throw ThermoControlError.writeFailed(targetKey)
        }
        logDebug("Set fan \(index) to \(Int(rpm)) RPM")
    }

    /// Set all fans to a specific RPM
    public func setAllFans(rpm: Float) throws {
        let count = try fanCount()

        // Validate against first fan's limits
        let limits = fanLimits(0)
        if limits.min > 0 && rpm < limits.min {
            throw ThermoControlError.rpmOutOfRange(
                requested: rpm, min: limits.min, max: limits.max
            )
        }
        if limits.max > 0 && rpm > limits.max {
            throw ThermoControlError.rpmOutOfRange(
                requested: rpm, min: limits.min, max: limits.max
            )
        }

        try Self.unlockIfNeeded(count: count, readMode: readFanMode, unlock: unlockFans)

        for i in 0..<count {
            let targetKey = SMCFanKey.key(SMCFanKey.target, fan: i)
            guard smc.writeKey(targetKey, bytes: floatToSMCBytes(rpm)) else {
                throw ThermoControlError.writeFailed(targetKey)
            }
            logDebug("Set fan \(i) to \(Int(rpm)) RPM")
        }
    }

    static func unlockIfNeeded(count: Int, readMode: (Int) -> UInt8?,
                               unlock: (Int) throws -> Void) throws {
        if (0..<count).contains(where: { readMode($0) != 1 }) {
            try unlock(count)
        }
    }

    // MARK: - Manual-Control Check

    /// Whether a manual-control session is engaged at the SMC: any fan in manual
    /// mode, or (M1-M4) Ftst still set, which keeps thermalmonitord off the fans
    /// even with every mode back on auto. Throws when a key can't be read, so the
    /// caller picks its own safe default rather than this guessing "auto".
    public func manualControlEngaged() throws -> Bool {
        let count = try fanCount()
        for i in 0..<count {
            let modeKey = SMCFanKey.key(modeKeyTemplate, fan: i)
            let result = smc.readKey(modeKey)
            guard result.success, let mode = result.bytes.first else {
                throw ThermoControlError.readFailed(modeKey)
            }
            if mode == 1 { return true }   // 1 = manual (see fanInfo)
            guard mode == 0 || mode == 3 else { throw ThermoControlError.readFailed(modeKey) }
        }
        if hasFtst {
            let result = smc.readKey(SMCFanKey.forceTest)
            guard result.success, let ftst = result.bytes.first else {
                throw ThermoControlError.readFailed(SMCFanKey.forceTest)
            }
            if ftst != 0 { return true }
        }
        return false
    }

    // MARK: - Reset

    /// Return fan modes and Ftst to system control. Leave targets alone:
    /// a zero target is unsafe if a fan is still in manual mode.
    public func resetAuto() throws {
        try Self.releaseFanModes(count: fanCount(), modeKeyTemplate: modeKeyTemplate, hasFtst: hasFtst) {
            smc.writeKey($0, bytes: [0])
        }
        try Self.confirmRelease(readManual: manualControlEngaged) {
            Thread.sleep(forTimeInterval: 0.1)
        }
        log("Reset to Apple defaults")
    }

    static func confirmRelease(readManual: () throws -> Bool, wait: () -> Void) throws {
        for _ in 0..<2 {
            do {
                if try !readManual() { return }
            } catch {
                // Firmware can briefly reject reads during mode transitions.
            }
            wait()
        }
        guard try !readManual() else { throw ThermoControlError.handbackUnconfirmed }
    }

    static func releaseFanModes(count: Int, modeKeyTemplate: String, hasFtst: Bool,
                                writeZero: (String) -> Bool) throws {
        var firstFailure: String?
        for i in 0..<count {
            let key = SMCFanKey.key(modeKeyTemplate, fan: i)
            if !writeZero(key) { firstFailure = firstFailure ?? key }
        }
        if hasFtst, !writeZero(SMCFanKey.forceTest) {
            firstFailure = firstFailure ?? SMCFanKey.forceTest
        }
        if let firstFailure { throw ThermoControlError.writeFailed(firstFailure) }
    }

    // MARK: - Thermal Sensor Keys

    /// All thermal sensor keys probed for `status()`. Keys absent on a given machine
    /// return nil from `readTemp` and are skipped. Single source of truth so the
    /// daemon's safety floor reads exactly the CPU/GPU subset `status()` would.
    public static let thermalKeys: [String] = [
        // CPU — aggregate (M5 Max verified)
        "TCDX", "TCHP", "TCMb",
        // CPU — per-core (Tp prefix, present across M1-M5 with varying mappings)
        "Tp01", "Tp02", "Tp03", "Tp04", "Tp05", "Tp06", "Tp07", "Tp08",
        "Tp09", "Tp0A", "Tp0B", "Tp0C", "Tp0D", "Tp0F", "Tp0G", "Tp0H",
        "Tp0J", "Tp0L", "Tp0P", "Tp0S", "Tp0T", "Tp0W", "Tp0X", "Tp0b",
        // CPU — M6 (Mac mini Mac18,5): P/S-cluster keys not in the list above, and the E cluster (Te prefix).
        // Without these the hottest M6 cores (Tp0g/Tp0j) are not watched.
        "Tp0E", "Tp0I", "Tp0d", "Tp0g", "Tp0j", "Tp0m", "Tp0o", "Tp0r",
        "Tp0t", "Tp0u", "Tp0w", "Tp0x", "Tp0y", "Tp0z",
        "Te07", "Te08", "Te09", "Te0c", "Te0e", "Te0f", "Te0g", "Te0h", "Te0i",
        // GPU (flt — M1-M4, and ioft 8-byte — M5 Max)
        "Tg05", "Tg0D", "Tg0L", "Tg0T", "Tg0f", "Tg0j",
        "TG0B", "TG0H", "TG0V",
        // GPU — M6 (Mac mini Mac18,5). None of the keys above exist on M6, so no GPU temperature was shown.
        "Tg01", "Tg07", "Tg08", "Tg09", "Tg0a", "Tg0b", "Tg0c", "Tg0d",
        "Tg10", "Tg17", "Tg1a", "Tg1b", "Tg1c", "Tg1d", "Tg1e", "Tg1f", "Tg1g", "Tg1h",
        // Memory
        "Tm02", "Tm06", "Tm08", "Tm09", "TRDX", "TMVR",
        // Power delivery
        "TPDX",
        // SSD
        "TH0x", "TH0A", "TH0B",
        // Ambient
        "TAOL", "TA0P",
        // Proximity
        "TS0P",
        // Battery
        "TB0T",
    ]

    /// The CPU (TC/Tp) and GPU (TG/Tg) subset the thermal safety floor watches —
    /// derived from `thermalKeys` so it can't drift from what `status()` reports.
    public static let safetyTempKeys: [String] = thermalKeys.filter(isSafetyTempKey)
    private static let otherTempKeys = thermalKeys.filter { !isSafetyTempKey($0) }

    private static func isSafetyTempKey(_ key: String) -> Bool {
        ["TC", "Tp", "TG", "Tg"].contains { key.hasPrefix($0) }
    }

    func readTemperatures(_ keys: [String]) -> [String: Float] {
        var temperatures: [String: Float] = [:]
        for key in keys {
            if let value = readTemp(key) { temperatures[key] = value }
        }
        return temperatures
    }

    /// Read one temperature key, decoding by returned size (flt 4-byte or ioft 8-byte).
    /// nil if absent, wrong size, or out of the sane 0–150°C range. Does NOT lock — the
    /// caller serializes SMC access (the daemon takes smcLock per key so a full sweep
    /// never blocks a client write for more than a single read).
    public func readTemp(_ key: String) -> Float? {
        let result = smc.readKey(key)
        guard result.success else { return nil }
        let temp: Float
        if result.size == 4 {
            temp = smcBytesToFloat(result.bytes, size: result.size)
        } else if result.size == 8 {
            temp = ioftBytesToFloat(result.bytes)
        } else {
            return nil
        }
        guard temp > 0, temp < 150 else { return nil }
        return (temp * 10).rounded() / 10
    }

    // MARK: - Status

    /// Read current fan speeds and temperatures
    public func status() throws -> ThermalStatus {
        try status(safetyTemperatures: nil)
    }

    /// Reuse the current control tick's CPU/GPU readings when building a full snapshot.
    func status(safetyTemperatures: [String: Float]?) throws -> ThermalStatus {
        let count = try fanCount()
        var fans: [ThermalStatus.FanStatus] = []

        for i in 0..<count {
            let info = try fanInfo(i)
            fans.append(ThermalStatus.FanStatus(
                index: i,
                actualRPM: Int(info.actualRPM),
                targetRPM: Int(info.targetRPM),
                minRPM: Int(info.minRPM),
                maxRPM: Int(info.maxRPM),
                mode: info.mode
            ))
        }

        var temps = readTemperatures(safetyTemperatures == nil ? Self.thermalKeys : Self.otherTempKeys)
        if let safetyTemperatures { temps.merge(safetyTemperatures) { _, sampled in sampled } }
        return ThermalStatus(fans: fans, temperatures: temps)
    }

    // MARK: - Discover

    /// Enumerate SMC keys. Optional prefix filter skips reads for non-matching keys.
    public func discover(prefix: String? = nil) -> [DiscoveredKey] {
        let count = smc.getKeyCount()
        var keys: [DiscoveredKey] = []

        for i: UInt32 in 0..<count {
            guard let keyName = smc.getKeyAtIndex(i) else { continue }

            // Skip non-matching keys early
            if let prefix = prefix, !keyName.hasPrefix(prefix) { continue }

            let info = smc.getKeyInfo(keyName)
            let result = smc.readKey(keyName)

            keys.append(DiscoveredKey(
                key: keyName,
                size: info?.size ?? 0,
                type: info?.type ?? "????",
                bytes: result.success ? result.bytes : []
            ))
        }

        return keys
    }

    // MARK: - Hardware Info

    /// Returns detected hardware capabilities
    public var hardwareInfo: String {
        let ftst = hasFtst ? "yes (M1-M4 path)" : "no (M5+ direct mode)"
        let modeKey = modeKeyTemplate == SMCFanKey.modeLower ? "F%dmd (lowercase)" : "F%dMd (uppercase)"
        return "Ftst unlock: \(ftst), Mode key: \(modeKey)"
    }

    // MARK: - Private Helpers

    private func readFanFloat(_ fan: Int, template: String) -> Float {
        let key = SMCFanKey.key(template, fan: fan)
        let result = smc.readKey(key)
        guard result.success else { return 0 }
        return smcBytesToFloat(result.bytes, size: result.size)
    }

    private func log(_ message: String) {
        Self.deliver(message, to: logSink) { TFLogger.shared.fan($0) }
    }

    private func logDebug(_ message: String) {
        Self.deliver(message, to: debugLogSink, fallback: TFLogger.fanDebug)
    }

    /// Send to `sink` when set, otherwise to `fallback`. The fallback runs only
    /// then, so a routed FanControl never initializes TFLogger.
    static func deliver(_ message: String, to sink: ((String) -> Void)?,
                        fallback: (String) -> Void) {
        if let sink { sink(message) } else { fallback(message) }
    }
}
