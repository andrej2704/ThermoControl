import Foundation

extension FanProfile {
    public static func loadSmart() -> FanProfile {
        let url = profilesDirectory.deletingLastPathComponent().appendingPathComponent("smart.json")
        return loadSmart(from: url, diagnostics: .shared)
    }

    static func loadSmart(from url: URL, diagnostics: ProfileLoadDiagnostics) -> FanProfile {
        var readData: Data?
        do {
            let data = try readProfileFile(url)
            readData = data
            let profile = try configuredSmart(from: data)
            diagnostics.clear(url)
            return profile
        } catch {
            let fileError = error as NSError
            if fileError.domain != NSCocoaErrorDomain || fileError.code != NSFileReadNoSuchFileError {
                diagnostics.reject(url, data: readData,
                                   message: "smart.json ignored: \(error.localizedDescription); using built-in Smart")
            } else {
                diagnostics.clear(url)
            }
            return .smart
        }
    }

    static func configuredSmart(from data: Data) throws -> FanProfile {
        let settings = try JSONDecoder().decode([String: Float].self, from: data)
        let keys: Set<String> = ["stopTemp", "startTemp", "ceilingTemp",
                                 "rampUpPerSec", "rampDownPerSec", "sustainedTriggerSec"]
        guard Set(settings.keys).isSubset(of: keys) else {
            throw ProfileFileError.invalid("unknown or unsupported Smart setting")
        }
        let defaults = smart.curve
        let stop = settings["stopTemp"] ?? defaults.stopTemp
        let start = settings["startTemp"] ?? defaults.startTemp
        let ceiling = settings["ceilingTemp"] ?? defaults.ceilingTemp
        let up = settings["rampUpPerSec"] ?? defaults.rampUpPerSec
        let down = settings["rampDownPerSec"] ?? defaults.rampDownPerSec
        let delay = settings["sustainedTriggerSec"] ?? defaults.sustainedTriggerSec
        guard (35...defaults.stopTemp).contains(stop), (40...defaults.startTemp).contains(start),
              start - stop >= defaults.startTemp - defaults.stopTemp,
              (65...defaults.ceilingTemp).contains(ceiling),
              (defaults.rampUpPerSec...1).contains(up), (0.005...defaults.rampDownPerSec).contains(down),
              (0...defaults.sustainedTriggerSec).contains(delay) else {
            throw ProfileFileError.invalid("settings must stay within the conservative Smart limits")
        }
        return FanProfile(id: smart.id, name: smart.name,
                          curve: Curve(stopTemp: stop, startTemp: start, ceilingTemp: ceiling,
                                       maxRPMPercent: defaults.maxRPMPercent, curveShape: defaults.curveShape,
                                       rampUpPerSec: up, rampDownPerSec: down, sustainedTriggerSec: delay))
    }
}
