//
//  ProfileTests.swift
//  ThermoControl
//

import Foundation
import Testing

@testable import ThermoControlCore

@Suite("Profiles")
struct ProfileTests {

    // MARK: - Launch restore resolution

    @Test("selectable(id:) resolves known profiles, including Smart, and falls back to Silent")
    func selectableResolution() {
        // Every built-in resolves to itself.
        #expect(FanProfile.selectable(id: "silent").id == "silent")
        #expect(FanProfile.selectable(id: "balanced").id == "balanced")
        #expect(FanProfile.selectable(id: "performance").id == "performance")
        #expect(FanProfile.selectable(id: "max").id == "max")
        // Smart resolves even though it isn't in `builtIn`.
        #expect(FanProfile.selectable(id: "smart").id == "smart")
        // Unknown id (a profile removed in a future version) and nil both fall to Silent.
        #expect(FanProfile.selectable(id: "does-not-exist").id == "silent")
        #expect(FanProfile.selectable(id: nil).id == "silent")
    }

    @Test func menuBarSelectionMatchesRestoredProfile() {
        let choices = FanProfile.menuBarProfiles
        #expect(choices.map(\.id) == ["silent", "smart", "balanced", "performance", "max"])
        for choice in choices {
            let restored = FanProfile.selectable(id: choice.id)
            #expect(choices.filter { $0.id == restored.id } == [choice])
        }
    }

    // MARK: - Built-in Profile Parameters

    @Test("Built-in profiles have correct curve parameters")
    func builtInCurves() {
        // Silent (Apple Default): hands-off
        #expect(FanProfile.silent.curve.handsOff == true)
        #expect(FanProfile.silent.name == "Silent (Apple Default)")

        // All active profiles share 50°C off threshold
        #expect(FanProfile.balanced.curve.stopTemp == 50)
        #expect(FanProfile.performance.curve.stopTemp == 50)
        #expect(FanProfile.max.curve.stopTemp == 50)
        #expect(FanProfile.smart.curve.stopTemp == 50)

        // Balanced: 50-55-70°C, 60% max, ease-in, 8s trigger
        #expect(FanProfile.balanced.curve.startTemp == 55)
        #expect(FanProfile.balanced.curve.ceilingTemp == 70)
        #expect(FanProfile.balanced.curve.maxRPMPercent == 0.60)
        #expect(FanProfile.balanced.curve.curveShape == .easeIn)
        #expect(FanProfile.balanced.curve.sustainedTriggerSec == 8)
        #expect(FanProfile.balanced.curve.instantEngage == false)

        // Performance: 50-55-65°C, 85% max, linear, 4s trigger
        #expect(FanProfile.performance.curve.startTemp == 55)
        #expect(FanProfile.performance.curve.ceilingTemp == 65)
        #expect(FanProfile.performance.curve.maxRPMPercent == 0.85)
        #expect(FanProfile.performance.curve.curveShape == .linear)
        #expect(FanProfile.performance.curve.sustainedTriggerSec == 4)
        #expect(FanProfile.performance.curve.instantEngage == false)

        // Max: 50-65-65°C, 100%, instant engage, 5s trigger
        #expect(FanProfile.max.curve.startTemp == 65)
        #expect(FanProfile.max.curve.ceilingTemp == 65)
        #expect(FanProfile.max.curve.maxRPMPercent == 1.0)
        #expect(FanProfile.max.curve.instantEngage == true)
        #expect(FanProfile.max.curve.sustainedTriggerSec == 5)
        #expect(FanProfile.max.curve.alwaysOn == false)

        // Smart: 50-53-85°C, 100%, S-curve, 6s trigger
        #expect(FanProfile.smart.curve.startTemp == 53)
        #expect(FanProfile.smart.curve.ceilingTemp == 85)
        #expect(FanProfile.smart.curve.maxRPMPercent == 1.0)
        #expect(FanProfile.smart.curve.curveShape == .sCurve)
        #expect(FanProfile.smart.curve.sustainedTriggerSec == 6)
    }

    @Test("Four built-in profiles exist")
    func builtInCount() {
        #expect(FanProfile.builtIn.count == 4)
        let ids = FanProfile.builtIn.map(\.id)
        #expect(ids.contains("silent"))
        #expect(ids.contains("balanced"))
        #expect(ids.contains("performance"))
        #expect(ids.contains("max"))
    }

    @Test("Profile round-trips through JSON")
    func jsonRoundTrip() throws {
        for profile in FanProfile.builtIn {
            let data = try JSONEncoder().encode(profile)
            let decoded = try JSONDecoder().decode(FanProfile.self, from: data)
            #expect(decoded == profile, "Round-trip failed for \(profile.name)")
        }
        // Also test Smart (not in builtIn but important)
        let smartData = try JSONEncoder().encode(FanProfile.smart)
        let smartDecoded = try JSONDecoder().decode(FanProfile.self, from: smartData)
        #expect(smartDecoded == FanProfile.smart)
    }

    @Test("Custom profile saves and loads")
    func saveLoad() throws {
        let custom = FanProfile(
            id: "test_custom",
            name: "Test Custom",
            curve: FanProfile.Curve(stopTemp: 45, startTemp: 55, ceilingTemp: 65,
                                    maxRPMPercent: 0.50, curveShape: .easeOut,
                                    rampUpPerSec: 0.08, sustainedTriggerSec: 3)
        )

        // A temporary folder, never the user's real profiles.
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tf-profiles-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        try custom.save(in: dir)

        let loaded = FanProfile.loadAll(from: dir, diagnostics: ProfileLoadDiagnostics { _ in })
        #expect(loaded.map(\.id) == FanProfile.menuBarProfiles.map(\.id) + [custom.id])
        #expect(FanProfile.selectable(id: custom.id, from: loaded) == custom)
        #expect(FanProfile.selectable(id: custom.id, from: FanProfile.menuBarProfiles) == .silent)
        let found = loaded.first { $0.id == "test_custom" }
        #expect(found != nil)
        #expect(found?.curve.startTemp == 55)
        #expect(found?.curve.maxRPMPercent == 0.50)
        #expect(found?.curve.curveShape == .easeOut)
        #expect(found?.curve.rampUpPerSec == 0.08)
        #expect(found?.curve.sustainedTriggerSec == 3)
    }

    @Test("Invalid and unsupported profiles do not reach the shared catalog")
    func rejectCustomFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }

        let valid = FanProfile(id: "desk", name: "Desk", curve: .init())
        let cases: [(String, FanProfile)] = [
            ("balanced", FanProfile(id: "balanced", name: "Replacement", curve: .init())),
            ("alias", valid),
            ("descending", FanProfile(id: "descending", name: "Descending", curve: .init(ceilingTemp: 54))),
            ("slow", FanProfile(id: "slow", name: "Slow", curve: .init(rampUpPerSec: 0.0001))),
            ("fixed", FanProfile(id: "fixed", name: "Fixed", curve: .init(alwaysOn: true))),
        ]
        for (filename, profile) in cases {
            try JSONEncoder().encode(profile).write(to: dir.appendingPathComponent("\(filename).json"))
        }

        let data = try JSONEncoder().encode(valid)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["customCurve2D"] = ["points": []]
        try JSONSerialization.data(withJSONObject: object).write(to: dir.appendingPathComponent("desk.json"))
        try Data(repeating: 32, count: 16_385).write(to: dir.appendingPathComponent("large.json"))
        var messages: [String] = []
        let diagnostics = ProfileLoadDiagnostics { messages.append($0) }
        #expect(FanProfile.loadAll(from: dir, diagnostics: diagnostics) == FanProfile.menuBarProfiles)
        #expect(messages.count == cases.count + 2)
        #expect(FanProfile.loadAll(from: dir, diagnostics: diagnostics) == FanProfile.menuBarProfiles)
        #expect(messages.count == cases.count + 2)
    }

    @Test("Custom saves reject unsafe filenames and non-finite curve inputs")
    func rejectInvalidSaves() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for profile in [
            FanProfile(id: "../escape", name: "Escape", curve: .init()),
            FanProfile(id: "nan", name: "NaN", curve: .init(stopTemp: .nan)),
            FanProfile(id: "infinite", name: "Infinite", curve: .init(rampDownPerSec: .infinity)),
        ] {
            #expect(throws: ProfileFileError.self) { try profile.save(in: dir) }
        }
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }

    @Test("Partial Smart tuning retains the adaptive profile and unchanged defaults")
    func smartOverrides() throws {
        let profile = try FanProfile.configuredSmart(from: Data("""
            {"stopTemp":45,"startTemp":48,"ceilingTemp":75,"rampUpPerSec":0.1,"sustainedTriggerSec":2}
            """.utf8))
        #expect(profile.id == FanProfile.smart.id)
        #expect(profile.curve == .init(stopTemp: 45, startTemp: 48, ceilingTemp: 75,
                                      maxRPMPercent: 1, curveShape: .sCurve, rampUpPerSec: 0.1,
                                      rampDownPerSec: 0.025, sustainedTriggerSec: 2))
    }

    @Test("Missing, malformed or weakening Smart settings fall back as a whole")
    func smartFallback() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("smart.json")
        var messages: [String] = []
        let diagnostics = ProfileLoadDiagnostics { messages.append($0) }
        #expect(FanProfile.loadSmart(from: file, diagnostics: diagnostics) == .smart)
        #expect(messages.isEmpty)
        for json in [
            #"{"ceilingTemp":75,"maxRPMPercent":0.5}"#,
            #"{"startTemp":51,"stopTemp":50}"#,
            #"{"rampUpPerSec":0.001}"#,
            #"{"ceilingTemp":90}"#,
            #"{"startTemp":null}"#,
            #"{"rampDownPerSec":"NaN"}"#,
            #"{"rampUpPerSec":1e100}"#,
            #"{"sustainedTriggerSec": true}"#,
        ] {
            try Data(json.utf8).write(to: file)
            let before = messages.count
            #expect(FanProfile.loadSmart(from: file, diagnostics: diagnostics) == .smart, "\(json)")
            #expect(FanProfile.loadSmart(from: file, diagnostics: diagnostics) == .smart, "\(json)")
            #expect(messages.count == before + 1)
        }
        try Data(#"{"ceilingTemp":75}"#.utf8).write(to: file)
        #expect(FanProfile.loadSmart(from: file, diagnostics: diagnostics).curve.ceilingTemp == 75)
    }

    @Test func profileDiagnosticsTrackDistinctErrorsForEachRevision() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("invalid.json")
        try Data("invalid".utf8).write(to: file)
        var messages: [String] = []
        let diagnostics = ProfileLoadDiagnostics { messages.append($0) }
        for message in ["first", "second", "first"] {
            diagnostics.reject(file, message: message)
        }
        #expect(messages == ["first", "second"])
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)],
                                              ofItemAtPath: file.path)
        diagnostics.reject(file, message: "first")
        #expect(messages == ["first", "second", "first"])
    }

    @Test("Safety threshold is 95°C")
    func safetyThreshold() {
        #expect(FanProfile.safetyTempThreshold == 95.0)
    }

    @Test("Hysteresis deadband is 5°C")
    func hysteresis() {
        #expect(FanProfile.hysteresisDegrees == 5.0)
    }

    // MARK: - Curve Shape Behavior

    @Test("Balanced ease-in curve: quiet at low temps, ramps harder at high")
    func balancedEaseIn() {
        let curve = FanProfile.balanced.curve

        // Below stop (50°C): fans off
        #expect(curve.targetPercent(at: 45, fansCurrentlyRunning: false) == nil)

        // At start (55°C): position=0, easeIn=0² → 0 (at minimum)
        let atStart = curve.targetPercent(at: 55, fansCurrentlyRunning: false)
        #expect(atStart != nil)
        #expect(atStart! >= 0)

        // At ceiling (70°C): should be at maxRPMPercent regardless of shape
        let atCeiling = curve.targetPercent(at: 70, fansCurrentlyRunning: true)
        #expect(atCeiling == 0.60)

        // Midpoint (62.5°C): position = 0.5, easeIn = 0.25, target = 0.25 * 0.60 = 0.15
        let atMid = curve.targetPercent(at: 62.5, fansCurrentlyRunning: true)
        #expect(atMid != nil)
        #expect(abs(atMid! - 0.15) < 0.001)

        // Compare: easeIn at midpoint (0.15) < linear midpoint (0.30)
        // This confirms easeIn is quieter at low temps
    }

    @Test("Performance linear curve: direct proportional response")
    func performanceLinear() {
        let curve = FanProfile.performance.curve

        // At ceiling (65°C): 85%
        #expect(curve.targetPercent(at: 65, fansCurrentlyRunning: true) == 0.85)

        // Midpoint (60°C): position = 0.5, linear = 0.5, target = 0.5 * 0.85 = 0.425
        let atMid = curve.targetPercent(at: 60, fansCurrentlyRunning: true)
        #expect(atMid != nil)
        #expect(abs(atMid! - 0.425) < 0.001)
    }

    @Test("Max profile: instant engage returns maxRPMPercent immediately")
    func maxInstantEngage() {
        let curve = FanProfile.max.curve

        // Below stop (50°C): fans off
        #expect(curve.targetPercent(at: 45, fansCurrentlyRunning: false) == nil)

        // In hysteresis (50-65°C), fans not running: stay off
        #expect(curve.targetPercent(at: 60, fansCurrentlyRunning: false) == nil)

        // In hysteresis (50-65°C), fans running: keep at minimum
        let hyst = curve.targetPercent(at: 60, fansCurrentlyRunning: true)
        #expect(hyst != nil)
        #expect(hyst! == 0.001)

        // At start (65°C): instantEngage → returns 1.0 immediately (no proportional curve)
        let atStart = curve.targetPercent(at: 65, fansCurrentlyRunning: false)
        #expect(atStart == 1.0)

        // Above start: still 1.0
        #expect(curve.targetPercent(at: 80, fansCurrentlyRunning: true) == 1.0)
    }

    @Test("Silent profile is hands-off")
    func silentHandsOff() {
        let curve = FanProfile.silent.curve
        #expect(curve.targetPercent(at: 50, fansCurrentlyRunning: false) == nil)
        #expect(curve.targetPercent(at: 70, fansCurrentlyRunning: false) == nil)
    }

    @Test("Smart profile has correct curve parameters")
    func smartCurve() {
        let smart = FanProfile.smart
        #expect(smart.curve.stopTemp == 50)
        #expect(smart.curve.startTemp == 53)
        #expect(smart.curve.ceilingTemp == 85)
        #expect(smart.curve.maxRPMPercent == 1.0)
        #expect(smart.curve.curveShape == .sCurve)
        #expect(smart.curve.handsOff == false)
        #expect(smart.curve.alwaysOn == false)
        #expect(smart.curve.instantEngage == false)
        #expect(smart.curve.sustainedTriggerSec == 6)
    }

    @Test("Balanced hysteresis: fans stay on between stop and start temps")
    func balancedHysteresis() {
        let curve = FanProfile.balanced.curve

        // 52°C: above stop (50), below start (55), fans running → keep at minimum
        let keepOn = curve.targetPercent(at: 52, fansCurrentlyRunning: true)
        #expect(keepOn != nil) // should return 0.001 (minimum hold signal)

        // 52°C: above stop (50), below start (55), fans NOT running → stay off
        let stayOff = curve.targetPercent(at: 52, fansCurrentlyRunning: false)
        #expect(stayOff == nil)

        // 48°C: below stop (50), fans running → turn off
        let turnOff = curve.targetPercent(at: 48, fansCurrentlyRunning: true)
        #expect(turnOff == nil)
    }

    // MARK: - Curve Shape Math

    @Test("S-curve shape produces correct values at key positions")
    func sCurveShape() {
        // Using a custom curve to test S-curve shape directly
        // stopTemp well below startTemp to avoid hysteresis interference
        let curve = FanProfile.Curve(stopTemp: -10, startTemp: 0, ceilingTemp: 100,
                                     maxRPMPercent: 1.0, curveShape: .sCurve)

        // At 0 (start): S-curve position=0, shaped=0
        let at0 = curve.targetPercent(at: 0, fansCurrentlyRunning: true)
        #expect(at0 != nil)
        #expect(abs(at0! - 0) < 0.001)

        // At 50 (midpoint): position=0.5, S-curve = 0.5²(3-2*0.5) = 0.25 * 2 = 0.5
        let at50 = curve.targetPercent(at: 50, fansCurrentlyRunning: true)
        #expect(at50 != nil)
        #expect(abs(at50! - 0.5) < 0.001)

        // At 100 (ceiling): capped at maxRPMPercent = 1.0
        let at100 = curve.targetPercent(at: 100, fansCurrentlyRunning: true)
        #expect(at100 == 1.0)
    }

    @Test("Ease-out curve is faster at low temps than ease-in")
    func easeOutVsEaseIn() {
        let easeOutCurve = FanProfile.Curve(stopTemp: -10, startTemp: 0, ceilingTemp: 100,
                                            maxRPMPercent: 1.0, curveShape: .easeOut)
        let easeInCurve = FanProfile.Curve(stopTemp: -10, startTemp: 0, ceilingTemp: 100,
                                           maxRPMPercent: 1.0, curveShape: .easeIn)

        // At position 0.25 (25°C):
        // easeOut = √0.25 = 0.5
        // easeIn = 0.25² = 0.0625
        let easeOutVal = easeOutCurve.targetPercent(at: 25, fansCurrentlyRunning: true)!
        let easeInVal = easeInCurve.targetPercent(at: 25, fansCurrentlyRunning: true)!

        #expect(easeOutVal > easeInVal) // easeOut is faster at low positions
        #expect(abs(easeOutVal - 0.5) < 0.001)
        #expect(abs(easeInVal - 0.0625) < 0.001)
    }

    // MARK: - Per-Profile Ramp Rates

    @Test("Each profile has distinct ramp rates matching its personality")
    func perProfileRampRates() {
        // Balanced: gentle
        #expect(FanProfile.balanced.curve.rampUpPerSec == 0.05)
        #expect(FanProfile.balanced.curve.rampDownPerSec == 0.025)

        // Performance: 2× Balanced ramp-up
        #expect(FanProfile.performance.curve.rampUpPerSec == 0.10)
        #expect(FanProfile.performance.curve.rampDownPerSec == 0.04)

        // Max: instant engage (rampUp ignored), gentle ramp-down
        #expect(FanProfile.max.curve.instantEngage == true)
        #expect(FanProfile.max.curve.rampDownPerSec == 0.025)

        // Smart: same base as Balanced (adaptive logic modifies at runtime)
        #expect(FanProfile.smart.curve.rampUpPerSec == 0.05)
        #expect(FanProfile.smart.curve.rampDownPerSec == 0.025)
    }

    @Test("Per-profile sustained trigger durations")
    func perProfileSustainedTriggers() {
        #expect(FanProfile.balanced.curve.sustainedTriggerSec == 8)     // Conservative
        #expect(FanProfile.performance.curve.sustainedTriggerSec == 4)  // Responsive
        #expect(FanProfile.max.curve.sustainedTriggerSec == 5)          // Attack dog threshold
        #expect(FanProfile.smart.curve.sustainedTriggerSec == 6)        // Proactive
    }
}
