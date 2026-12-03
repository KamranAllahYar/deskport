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
    /// Shape of the phone-side display behind an app opened as its own Mac window.
    var appWindowShape: AppWindowShape = .phone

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
        appWindowShape = try c.decodeIfPresent(AppWindowShape.self, forKey: .appWindowShape) ?? d.appWindowShape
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

    /// One app on its own new display, shown in its own Mac window. Closing the window moves the
    /// app back to the phone screen instead of quitting it.
    func appWindowArguments(serial: String, package: String, title: String, audio: Bool) -> [String] {
        var args = [
            "-s", serial,
            "--new-display=\(appWindowShape.spec)",
            "--start-app=\(package)",
            "--no-vd-system-decorations",       // no launcher or bars: just the app
            "--no-vd-destroy-content",          // on close, move the app to the phone instead of killing it
            "--display-ime-policy=hide",        // type with the Mac keyboard; no on-screen keyboard in the window
            "--video-codec=\(codec.rawValue)",
            "--max-fps=\(fps)",
            "--video-bit-rate=\(bitrateMbps)M",
            "--stay-awake",
            "--mouse-bind=+hbs:bhsn",
            "--window-title=\(title)",
        ]
        if !audio { args.append("--no-audio") }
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

/// The display shape behind an app window, as scrcpy's `--new-display` value.
enum AppWindowShape: String, Codable, CaseIterable, Identifiable {
    case phone, tablet, wide
    var id: String { rawValue }
    var title: String {
        switch self {
        case .phone: "Phone (tall)"
        case .tablet: "Tablet"
        case .wide: "Wide (desktop layout)"
        }
    }
    var spec: String {
        switch self {
        case .phone: "1080x2340/440"
        case .tablet: "1600x2560/320"
        case .wide: "1920x1080/200"
        }
    }
}

/// One running scrcpy window: either the phone's desktop display, or a single app on its own display.
@MainActor
final class ScrcpySession: ObservableObject, Identifiable {
    enum Phase: Equatable { case starting, running(display: Int), ended(String?) }

    let id = UUID()
    let serial: String
    /// Set for an app window; nil for the desktop.
    let app: LaunchableApp?
    /// Whether this session forwards the phone's audio (only one session should).
    private(set) var hasAudio = false
    @Published private(set) var phase: Phase = .starting
    @Published private(set) var log: [String] = []

    private var process: Process?
    private var buffer = ""
    private var pendingDisplay: Int?
    /// Called once when the scrcpy process exits.
    var onEnd: (() -> Void)?

    var displayID: Int? { if case .running(let d) = phase { return d }; return nil }
    var isActive: Bool { if case .ended = phase { return false }; return true }

    var pid: pid_t? { process?.processIdentifier }

    init(serial: String, app: LaunchableApp? = nil) {
        self.serial = serial
        self.app = app
    }

    /// Ends a session that couldn't start (e.g. the desktop display wasn't created).
    func fail(_ message: String) {
        append("ERROR: " + message)
        phase = .ended(message)
        onEnd?()
        onEnd = nil
    }

    /// Shows an existing display (the desktop).
    func start(toolchain: Toolchain, options: SessionOptions, displayID: Int, title: String) {
        pendingDisplay = displayID
        hasAudio = options.audio
        run(toolchain: toolchain, arguments: options.scrcpyArguments(serial: serial, displayID: displayID, title: title))
    }

    /// Opens `app` on a new display of its own, in its own window.
    func startAppWindow(toolchain: Toolchain, options: SessionOptions, audio: Bool, iconDir: URL?) {
        guard let app else { fail("No app to open."); return }
        hasAudio = audio
        var environment: [String: String] = [:]
        if let iconDir { environment["SCRCPY_ICON_DIR"] = iconDir.path }
        run(toolchain: toolchain,
            arguments: options.appWindowArguments(serial: serial, package: app.package, title: app.label, audio: audio),
            environment: environment)
    }

    private func run(toolchain: Toolchain, arguments: [String], environment: [String: String] = [:]) {
        guard let scrcpy = toolchain.scrcpy else { fail("scrcpy was not found."); return }
        let process = Process()
        process.executableURL = scrcpy
        process.arguments = arguments

        process.environment = ProcessInfo.processInfo.environment
            .merging(toolchain.scrcpyEnvironment) { _, new in new }
            .merging(environment) { _, new in new }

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
            // "[server] INFO: New display: 1080x2340/440 (id=14)" for an app window.
            if phase == .starting, line.contains("New display:"),
               let range = line.range(of: #"\(id=(\d+)\)"#, options: .regularExpression),
               let display = Int(line[range].dropFirst(4).dropLast()) {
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
