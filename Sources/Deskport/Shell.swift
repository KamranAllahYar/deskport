import Foundation

/// Result of running a command-line tool.
struct CommandResult: Sendable {
    var status: Int32
    var stdout: String
    var stderr: String
    var timedOut: Bool = false

    var ok: Bool { status == 0 && !timedOut }
    /// stdout and stderr, trimmed, for showing to the user.
    var combined: String {
        [stdout, stderr].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

enum Shell {
    /// Runs `executable` with `arguments` off the main thread and returns its output.
    /// The process is terminated if it runs longer than `timeout` seconds.
    static func run(_ executable: URL, _ arguments: [String],
                    environment: [String: String]? = nil,
                    timeout: TimeInterval = 20) async -> CommandResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = executable
                process.arguments = arguments
                if let environment {
                    process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
                }
                let out = Pipe(), err = Pipe()
                process.standardOutput = out
                process.standardError = err
                process.standardInput = FileHandle.nullDevice

                do { try process.run() } catch {
                    continuation.resume(returning: CommandResult(status: -1, stdout: "", stderr: error.localizedDescription))
                    return
                }

                // Kill the process if it hangs (e.g. `adb pair` waiting on a bad address).
                var timedOut = false
                let killer = DispatchWorkItem {
                    if process.isRunning { timedOut = true; process.terminate() }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)

                // Drain both pipes concurrently so a full pipe buffer can't deadlock us.
                var outData = Data(), errData = Data()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async { outData = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
                group.enter()
                DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
                group.wait()
                process.waitUntilExit()
                killer.cancel()

                continuation.resume(returning: CommandResult(
                    status: process.terminationStatus,
                    stdout: String(decoding: outData, as: UTF8.self).replacingOccurrences(of: "\r", with: ""),
                    stderr: String(decoding: errData, as: UTF8.self).replacingOccurrences(of: "\r", with: ""),
                    timedOut: timedOut))
            }
        }
    }
}

/// Finds adb and scrcpy: the copies bundled in Deskport.app first, then the usual install
/// locations (GUI apps don't inherit the shell's PATH).
struct Toolchain: Equatable {
    var adb: URL?
    var scrcpy: URL?
    /// Data files for a bundled scrcpy. Only set when `scrcpy` is the bundled copy, because
    /// scrcpy and its server must come from the same release.
    var scrcpyServer: URL?
    var scrcpyIconDir: URL?
    var adbIsBundled = false
    var scrcpyIsBundled = false

    var isComplete: Bool { adb != nil && scrcpy != nil }

    /// Environment that points scrcpy at the right adb and data files.
    var scrcpyEnvironment: [String: String] {
        var env: [String: String] = [:]
        if let adb { env["ADB"] = adb.path }
        if let scrcpyServer { env["SCRCPY_SERVER_PATH"] = scrcpyServer.path }
        if let scrcpyIconDir { env["SCRCPY_ICON_DIR"] = scrcpyIconDir.path }
        return env
    }

    static func locate() -> Toolchain {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let env = ProcessInfo.processInfo.environment

        // Inside the app: Contents/Helpers/{adb,scrcpy} and Contents/Resources/scrcpy/{scrcpy-server,*.png}.
        let helpers = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers")
        let data = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/scrcpy")
        func bundled(_ name: String) -> URL? {
            let url = helpers.appendingPathComponent(name)
            return fm.isExecutableFile(atPath: url.path) ? url : nil
        }

        var toolchain = Toolchain()
        if let adb = bundled("adb") {
            toolchain.adb = adb
            toolchain.adbIsBundled = true
        }
        let server = data.appendingPathComponent("scrcpy-server")
        if let scrcpy = bundled("scrcpy"), fm.fileExists(atPath: server.path) {
            toolchain.scrcpy = scrcpy
            toolchain.scrcpyServer = server
            toolchain.scrcpyIconDir = data
            toolchain.scrcpyIsBundled = true
        }
        if toolchain.isComplete { return toolchain }

        var dirs = ["/opt/homebrew/bin", "/usr/local/bin"]
        for key in ["ANDROID_HOME", "ANDROID_SDK_ROOT"] {
            if let sdk = env[key] { dirs.append(sdk + "/platform-tools") }
        }
        dirs.append(home + "/Library/Android/sdk/platform-tools")
        dirs += (env["PATH"] ?? "").split(separator: ":").map(String.init)

        func find(_ name: String) -> URL? {
            for dir in dirs {
                let path = (dir as NSString).appendingPathComponent(name)
                if fm.isExecutableFile(atPath: path) { return URL(fileURLWithPath: path) }
            }
            return nil
        }

        if toolchain.adb == nil { toolchain.adb = find("adb") }
        if toolchain.scrcpy == nil { toolchain.scrcpy = find("scrcpy") }
        return toolchain
    }
}
