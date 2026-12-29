import Darwin
import Foundation

public enum LegacyThermalForge {
    private static let label = "com.thermalforge.daemon"
    private static let plist = "/Library/LaunchDaemons/\(label).plist"
    private static let binary = "/usr/local/bin/thermalforge"
    private static let socket = "/var/run/thermalforge.sock"
    private static let app = "/Applications/ThermalForge.app"

    private struct MigrationError: LocalizedError {
        let detail: String
        var errorDescription: String? { "Couldn't remove legacy ThermalForge: \(detail)" }
    }

    public static func removeIfPresent(rerun: String) throws -> Bool {
        var launchd = LaunchdControl.system
        let launchctl = launchd.launchctl
        launchd.isRegistered = {
            let result = try launchctl(["print", "system/\(label)"])
            if result.status == 0 { return true }
            if result.output.contains("Could not find service \"\(label)\"") { return false }
            throw MigrationError(detail: SystemTools.exitDetail(tool: "launchctl print",
                status: result.status, output: result.output))
        }

        return try removeIfPresent(
            launchd: launchd, rerun: rerun,
            exists: { path in
                var info = stat()
                if lstat(path, &info) == 0 { return true }
                let code = errno
                if code == ENOENT { return false }
                throw posixError(path, code)
            },
            stopApp: {
                let name = "ThermalForgeApp"
                if case .failed(let detail) = SystemTools.stopApp(
                    isRunning: { SystemTools.processRunning(name, uid: nil) },
                    kill: { SystemTools.run("/usr/bin/killall", [name]) }) {
                    throw MigrationError(detail: detail)
                }
            },
            resetThroughDaemon: {
                try DaemonClient(socketPath: socket).execute(.resetAuto)
                try verifyAuto(FanControl())
            },
            resetDirectly: {
                let control = try FanControl()
                try control.resetAuto()
                try verifyAuto(control)
            },
            isListening: { ThermoControlDaemon.isListening(at: socket) },
            remove: { path in
                if path == app {
                    do {
                        try FileManager.default.removeItem(atPath: path)
                    } catch let error as CocoaError where error.code == .fileNoSuchFile {
                        return
                    }
                } else if unlink(path) != 0 {
                    let code = errno
                    if code != ENOENT { throw posixError(path, code) }
                }
            })
    }

    private static func verifyAuto(_ control: FanControl) throws {
        guard try !control.manualControlEngaged() else {
            throw MigrationError(detail: "fan control did not return to Apple auto.")
        }
    }

    private static func posixError(_ path: String, _ code: Int32) -> MigrationError {
        MigrationError(detail: "\(path): \(String(cString: strerror(code)))")
    }

    static func removeIfPresent(
        launchd: LaunchdControl, rerun: String,
        exists: (String) throws -> Bool, stopApp: () throws -> Void,
        resetThroughDaemon: () throws -> Void, resetDirectly: () throws -> Void,
        isListening: () -> Bool, remove: (String) throws -> Void
    ) throws -> Bool {
        let registered = try launchd.isRegistered()
        let artifacts = try [plist, binary, socket, app].filter(exists)
        guard registered || !artifacts.isEmpty else { return false }

        try stopApp()
        var usedDirectReset = false
        if registered || artifacts.contains(socket) {
            do {
                try resetThroughDaemon()
            } catch {
                // Older protocols and unresponsive daemons need a direct release.
                try resetDirectly()
                usedDirectReset = true
            }
        }
        do {
            try launchd.bootoutIfRegistered(label: label, rerun: rerun)
        } catch LaunchdError.bootoutFailed(let status, let detail, _) {
            throw MigrationError(detail: "bootout failed\(LaunchdError.cause(detail, status)). Re-run: \(rerun)")
        } catch LaunchdError.stillRegistered(let seconds, _) {
            throw MigrationError(detail: "the daemon is still registered after \(seconds)s. Re-run: \(rerun)")
        }
        guard !isListening() else {
            throw MigrationError(detail: "its control socket is still active. Stop the old daemon and re-run: \(rerun)")
        }
        // A daemon that couldn't acknowledge auto might have re-applied its hold
        // between the direct reset and bootout.
        if usedDirectReset { try resetDirectly() }
        for path in artifacts { try remove(path) }
        return true
    }
}
