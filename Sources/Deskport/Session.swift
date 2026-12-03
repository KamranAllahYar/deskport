import Foundation

/// Video and window options for a desktop session.
struct SessionOptions: Codable, Equatable {
    enum Codec: String, Codable, CaseIterable, Identifiable {
        case h264, h265
        var id: String { rawValue }
        var title: String { self == .h264 ? "H.264 (most compatible)" : "H.265 (sharper at the same bitrate)" }
    }

    static let resolutions = ["1280x720", "1600x900", "1920x1080", "2560x1440"]
    static let frameRates = [30, 60, 90, 120]
    static let bitrates = [4, 8, 16, 24, 32]

    var resolution = "1920x1080"
    var dpi = 160
    var fps = 60
    var bitrateMbps = 16
    var codec: Codec = .h265
    var audio = true
    var turnScreenOff = false
    var fullscreen = false
    /// Stop the phone from locking (which blacks out the desktop) while a session is open.
    var keepAwake = true

    init() {}

    // Decode field by field so settings saved by older versions keep working.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = SessionOptions()
        resolution = try c.decodeIfPresent(String.self, forKey: .resolution) ?? d.resolution
        dpi = try c.decodeIfPresent(Int.self, forKey: .dpi) ?? d.dpi
        fps = try c.decodeIfPresent(Int.self, forKey: .fps) ?? d.fps
        bitrateMbps = try c.decodeIfPresent(Int.self, forKey: .bitrateMbps) ?? d.bitrateMbps
        codec = try c.decodeIfPresent(Codec.self, forKey: .codec) ?? d.codec
        audio = try c.decodeIfPresent(Bool.self, forKey: .audio) ?? d.audio
        turnScreenOff = try c.decodeIfPresent(Bool.self, forKey: .turnScreenOff) ?? d.turnScreenOff
        fullscreen = try c.decodeIfPresent(Bool.self, forKey: .fullscreen) ?? d.fullscreen
        keepAwake = try c.decodeIfPresent(Bool.self, forKey: .keepAwake) ?? d.keepAwake
    }

    func scrcpyArguments(serial: String, displayID: Int, title: String) -> [String] {
        var args = [
            "-s", serial,
            "--display-id=\(displayID)",       // the external desktop display Deskport created
            "--video-codec=\(codec.rawValue)",
            "--max-fps=\(fps)",
            "--video-bit-rate=\(bitrateMbps)M",
            "--stay-awake",
            // Desktop-style mouse: right-click goes to Android (context menus, window menus),
            // middle = Home, back/forward side buttons = Back / Recents. With Shift held:
            // right = Back, middle = Home, 4th = Recents, 5th = notifications.
            "--mouse-bind=+hbs:bhsn",
            "--window-title=\(title)",
        ]
        if !audio { args.append("--no-audio") }
        if turnScreenOff { args.append("--turn-screen-off") }
        if fullscreen { args.append("--fullscreen") }
        return args
    }

    static func load() -> SessionOptions {
        guard let data = UserDefaults.standard.data(forKey: "sessionOptions"),
              let options = try? JSONDecoder().decode(SessionOptions.self, from: data) else { return SessionOptions() }
        return options
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: "sessionOptions") }
    }
}

/// One running scrcpy window showing the phone's virtual desktop.
@MainActor
final class DesktopSession: ObservableObject {
    enum Phase: Equatable { case starting, running(display: Int), ended(String?) }

    let serial: String
    @Published private(set) var phase: Phase = .starting
    @Published private(set) var log: [String] = []

    private var process: Process?
    private var buffer = ""
    private var pendingDisplay: Int?
    /// Called once when the scrcpy process exits.
    var onEnd: (() -> Void)?

    var displayID: Int? { if case .running(let d) = phase { return d }; return nil }
    var isActive: Bool { if case .ended = phase { return false }; return true }

    init(serial: String) { self.serial = serial }

    /// Ends a session that couldn't start (e.g. the desktop display wasn't created).
    func fail(_ message: String) {
        append("ERROR: " + message)
        phase = .ended(message)
        onEnd?()
        onEnd = nil
    }

    func start(toolchain: Toolchain, options: SessionOptions, displayID: Int, title: String) {
        guard let scrcpy = toolchain.scrcpy else { fail("scrcpy was not found."); return }
        self.pendingDisplay = displayID
        let process = Process()
        process.executableURL = scrcpy
        process.arguments = options.scrcpyArguments(serial: serial, displayID: displayID, title: title)

        process.environment = ProcessInfo.processInfo.environment
            .merging(toolchain.scrcpyEnvironment) { _, new in new }

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            let text = String(decoding: data, as: UTF8.self)
            Task { @MainActor in self?.ingest(text) }
        }
        process.terminationHandler = { [weak self] p in
            pipe.fileHandleForReading.readabilityHandler = nil
            let status = p.terminationStatus
            Task { @MainActor in self?.finish(status: status) }
        }

        append("$ scrcpy " + (process.arguments ?? []).joined(separator: " "))
        do {
            try process.run()
            self.process = process
        } catch {
            fail("Could not start scrcpy: \(error.localizedDescription)")
        }
    }

    func stop() {
        process?.terminate()
    }

    private func ingest(_ text: String) {
        buffer += text.replacingOccurrences(of: "\r", with: "")
        while let newline = buffer.firstIndex(of: "\n") {
            let line = String(buffer[..<newline])
            buffer.removeSubrange(...newline)
            append(line)
            // "[server] INFO: Device: [Google] google Pixel 8 Pro (Android 17)" means the server
            // is up. (scrcpy's own client lines are buffered when piped, so they arrive late.)
            if phase == .starting, line.contains("INFO: Device:"), let display = pendingDisplay {
                phase = .running(display: display)
            }
        }
    }

    private func finish(status: Int32) {
        if !buffer.isEmpty { append(buffer); buffer = "" }
        process = nil
        if status == 0 {
            phase = .ended(nil)
        } else {
            let lastError = log.last { $0.contains("ERROR") }?
                .replacingOccurrences(of: "ERROR: ", with: "")
            phase = .ended(lastError ?? "scrcpy stopped with code \(status).")
        }
        onEnd?()
        onEnd = nil
    }

    private func append(_ line: String) {
        guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        log.append(line)
        if log.count > 500 { log.removeFirst(log.count - 500) }
    }
}
