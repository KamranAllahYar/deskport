import Foundation

/// A device as listed by `adb devices -l`.
struct ADBDevice: Identifiable, Hashable, Sendable {
    enum State: String, Sendable { case device, unauthorized, offline, other }

    var serial: String
    var state: State
    var model: String

    var id: String { serial }
    var isWireless: Bool { serial.contains("._adb-tls-connect.") || serial.contains(":") }
    var displayName: String { model.isEmpty ? serial : model.replacingOccurrences(of: "_", with: " ") }
}

/// Details read from a connected phone.
struct DeviceInfo: Sendable, Equatable {
    var manufacturer = ""
    var model = ""
    var androidVersion = ""
    var sdk = 0
    var hardwareSerial = ""
    var screen = ""
    var wifiIP: String?
    var supportsFreeform = false
    var desktopSettings: [String: String] = [:]
    var awake = true
    var locked = false

    var desktopModeEnabled: Bool {
        DesktopMode.settings.allSatisfy { desktopSettings[$0] == "1" }
    }
}

/// A service found with `adb mdns services`.
struct MDNSService: Identifiable, Hashable, Sendable {
    enum Kind: Sendable { case connect, pairing, legacy }
    var name: String
    var kind: Kind
    var address: String
    var id: String { "\(name)|\(address)" }
}

/// An app on the phone that has a launcher icon.
struct LaunchableApp: Identifiable, Hashable, Sendable {
    var component: String           // e.g. com.android.chrome/com.google.android.apps.chrome.Main
    var package: String { String(component.split(separator: "/").first ?? "") }
    var name: String?               // real label, when scrcpy could read it
    var id: String { component }
    var label: String { name ?? AppLabels.label(for: package) }
}

/// The global settings that turn on Android's freeform windows and desktop experience.
/// (`force_desktop_mode_on_external_displays` isn't used: Android clears it at every boot, and
/// the external desktop display below doesn't need it.)
enum DesktopMode {
    static let settings = [
        "enable_freeform_support",
        "force_resizable_activities",
        "enable_non_resizable_multi_window",
        "override_desktop_experience_features",   // Android 16+: "Enable desktop experience features"
    ]
}

/// A failure with a message that can be shown as is.
struct DeskportError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

/// Thin async wrapper around the adb command line.
struct ADB: Sendable {
    let executable: URL

    func run(_ args: [String], timeout: TimeInterval = 20) async -> CommandResult {
        await Shell.run(executable, args, timeout: timeout)
    }

    func shell(_ serial: String, _ command: String, timeout: TimeInterval = 20) async -> CommandResult {
        await run(["-s", serial, "shell", command], timeout: timeout)
    }

    func version() async -> String {
        let r = await run(["version"])
        return r.stdout.split(separator: "\n").prefix(2).joined(separator: " · ")
    }

    func startServer() async { _ = await run(["start-server"], timeout: 15) }

    func restartServer() async {
        _ = await run(["kill-server"], timeout: 10)
        await startServer()
    }

    func devices() async -> [ADBDevice] {
        let r = await run(["devices", "-l"], timeout: 10)
        return r.stdout.split(separator: "\n").dropFirst().compactMap { line in
            let parts = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard parts.count >= 2 else { return nil }
            let model = parts.first { $0.hasPrefix("model:") }.map { String($0.dropFirst(6)) } ?? ""
            return ADBDevice(serial: parts[0], state: ADBDevice.State(rawValue: parts[1]) ?? .other, model: model)
        }
    }

    /// Reads everything we show about a phone in one adb round trip.
    func info(_ serial: String) async -> DeviceInfo? {
        let marker = "@@"
        var parts = [
            "getprop ro.product.manufacturer", "getprop ro.product.model",
            "getprop ro.build.version.release", "getprop ro.build.version.sdk",
            "getprop ro.serialno", "wm size | tail -1",
            "ip -f inet addr show wlan0 2>/dev/null | grep -m1 'inet '",
            "pm has-feature android.software.freeform_window_management && echo yes || echo no",
            "dumpsys power 2>/dev/null | grep -m1 mWakefulness=",
            "dumpsys window 2>/dev/null | grep -m1 isKeyguardShowing",
        ]
        parts += DesktopMode.settings.map { "settings get global \($0)" }
        let command = parts.joined(separator: "; echo \(marker); ")
        let r = await shell(serial, command, timeout: 15)
        guard r.status == 0 else { return nil }
        let f = r.stdout.components(separatedBy: marker + "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard f.count >= parts.count else { return nil }

        var info = DeviceInfo()
        info.manufacturer = f[0]
        info.model = f[1]
        info.androidVersion = f[2]
        info.sdk = Int(f[3]) ?? 0
        info.hardwareSerial = f[4]
        info.screen = f[5].components(separatedBy: ": ").last ?? ""
        if let inet = f[6].split(separator: " ").firstIndex(of: "inet") {
            let fields = f[6].split(separator: " ")
            if inet + 1 < fields.count { info.wifiIP = String(fields[inet + 1].split(separator: "/")[0]) }
        }
        info.supportsFreeform = f[7].hasSuffix("yes") || f[7] == "true"
        info.awake = f[8].hasSuffix("Awake")
        info.locked = f[9].hasSuffix("true")
        for (i, key) in DesktopMode.settings.enumerated() { info.desktopSettings[key] = f[10 + i] }
        return info
    }

    func putSetting(_ serial: String, _ key: String, _ value: String) async -> CommandResult {
        if value == "null" { return await shell(serial, "settings delete global \(key)") }
        return await shell(serial, "settings put global \(key) \(value)")
    }

    func wake(_ serial: String) async { _ = await shell(serial, "input keyevent KEYCODE_WAKEUP") }

    // MARK: Desktop display

    static let overlaySetting = "overlay_display_devices"

    func overlayDisplays(_ serial: String) async -> String {
        await shell(serial, "settings get global \(Self.overlaySetting)").stdout
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func setOverlayDisplays(_ serial: String, _ value: String) async -> CommandResult {
        if value.isEmpty || value == "null" { return await shell(serial, "settings delete global \(Self.overlaySetting)") }
        return await shell(serial, "settings put global \(Self.overlaySetting) '\(value)'")
    }

    /// Creates a display that Android treats as an external monitor and returns its ID.
    ///
    /// A scrcpy `--new-display` virtual display never gets Android's desktop (window title bars,
    /// desks, the desktop taskbar): `DisplayContent.isEligibleForDesktopMode()` requires
    /// `FLAG_ALLOWS_CONTENT_MODE_SWITCH` and no `FLAG_SHOULD_SHOW_SYSTEM_DECORATIONS`. An overlay
    /// display created without flags gets the first, and the `external` type makes the launcher
    /// add a taskbar. Android keeps such a display disabled until it's enabled explicitly.
    func createDesktopDisplay(_ serial: String, resolution: String, dpi: Int) async -> Result<Int, DeskportError> {
        let spec = "\(resolution)/\(dpi),external"
        // Never swap a display out from under open windows (e.g. after a resolution change):
        // Android's desktop code can crash SystemUI when a window's old display disappears
        // mid-session. Remove the old one first so its apps move back to the phone.
        let current = await overlayDisplays(serial)
        if !current.isEmpty, current != "null", current != spec {
            _ = await setOverlayDisplays(serial, "")
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(300))
                if await overlayDisplayID(serial) == nil { break }
            }
        }
        let set = await setOverlayDisplays(serial, spec)
        guard set.ok else { return .failure(DeskportError("Could not create the desktop display: \(set.combined)")) }

        var displayID: Int?
        for _ in 0..<30 {
            if let id = await overlayDisplayID(serial) { displayID = id; break }
            try? await Task.sleep(for: .milliseconds(300))
        }
        guard let displayID else { return .failure(DeskportError("The phone didn't create the desktop display. This needs Android 16 QPR1 or later.")) }

        _ = await shell(serial, "cmd display enable-display \(displayID)")
        for _ in 0..<30 {
            let r = await shell(serial, "dumpsys window displays | grep -c 'Display: mDisplayId=\(displayID) '")
            if (Int(r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) > 0 { return .success(displayID) }
            try? await Task.sleep(for: .milliseconds(300))
        }
        return .failure(DeskportError("The phone created the desktop display but didn't turn it on."))
    }

    /// ID of the overlay display, from lines like
    /// `mBaseDisplayInfo=DisplayInfo{"Overlay #2", displayId 3, … uniqueId "overlay:2", …}`.
    private func overlayDisplayID(_ serial: String) async -> Int? {
        let r = await shell(serial, "dumpsys display | grep 'mBaseDisplayInfo=DisplayInfo{\"Overlay #'")
        for line in r.stdout.split(separator: "\n") where line.contains("uniqueId \"overlay:") {
            if let range = line.range(of: #"displayId (\d+)"#, options: .regularExpression),
               let id = Int(line[range].filter(\.isNumber)) {
                return id
            }
        }
        return nil
    }

    func launchableApps(_ serial: String) async -> [LaunchableApp] {
        let r = await shell(serial, "cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER", timeout: 20)
        var seen = Set<String>()
        return r.stdout.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.contains("/") && !$0.contains(" ") }
            .compactMap { comp in
                let app = LaunchableApp(component: comp)
                return seen.insert(app.package).inserted ? app : nil
            }
            .sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
    }

    /// Opens an app as a resizable (freeform) window on the given display.
    /// Has the phone draw app icons with Deskport's scrcpy-server (`DeskportIcons`, see patches/) and
    /// copies the PNGs, named `<package>.png`, into `directory`. No packages means every launchable app.
    func exportAppIcons(_ serial: String, server: URL, packages: [String] = [], into directory: URL,
                        size: Int = 256) async -> Bool {
        // Unique names, so a single-app export can run while the full one does.
        let runID = UUID().uuidString.prefix(8)
        let remoteJar = "/data/local/tmp/deskport-icons-\(runID).jar"
        let remoteDir = "/data/local/tmp/deskport-icons-\(runID)"
        guard await run(["-s", serial, "push", server.path, remoteJar], timeout: 60).ok else { return false }
        let list = packages.filter { $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" } }
            .joined(separator: " ")
        let r = await shell(serial, "rm -rf \(remoteDir); CLASSPATH=\(remoteJar) app_process / com.genymobile.scrcpy.DeskportIcons \(size) \(remoteDir) \(list)",
                            timeout: 120)
        defer { Task { _ = await shell(serial, "rm -rf \(remoteDir) \(remoteJar)") } }
        guard r.stdout.contains("ok ") else { return false }

        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("deskport-icons-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: staging) }
        guard await run(["-s", serial, "pull", remoteDir, staging.path], timeout: 120).ok else { return false }
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        for name in (try? fm.contentsOfDirectory(atPath: staging.path)) ?? [] where name.hasSuffix(".png") {
            let target = directory.appendingPathComponent(name)
            try? fm.removeItem(at: target)
            try? fm.moveItem(at: staging.appendingPathComponent(name), to: target)
        }
        return true
    }

    func launch(_ serial: String, component: String, display: Int) async -> CommandResult {
        await shell(serial, "am start --display \(display) --windowingMode 5 -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -f 0x10000000 -n \(component)")
    }

    func mdnsServices() async -> [MDNSService] {
        let r = await run(["mdns", "services"], timeout: 10)
        return r.stdout.split(separator: "\n").compactMap { line in
            let p = line.split(whereSeparator: { $0 == "\t" || $0 == " " }).map(String.init)
            guard p.count >= 3 else { return nil }
            let kind: MDNSService.Kind
            switch p[1] {
            case let t where t.hasPrefix("_adb-tls-connect"): kind = .connect
            case let t where t.hasPrefix("_adb-tls-pairing"): kind = .pairing
            case let t where t.hasPrefix("_adb._tcp"): kind = .legacy
            default: return nil
            }
            return MDNSService(name: p[0], kind: kind, address: p[2])
        }
    }

    func pair(address: String, code: String) async -> CommandResult {
        await run(["pair", address, code], timeout: 30)
    }

    func connect(address: String) async -> CommandResult {
        await run(["connect", address], timeout: 20)
    }

    func disconnect(_ serial: String) async -> CommandResult {
        await run(["disconnect", serial], timeout: 10)
    }

    /// Puts a USB-connected phone into TCP mode on port 5555 and connects to it.
    func switchToWifi(_ serial: String, ip: String) async -> CommandResult {
        let r = await run(["-s", serial, "tcpip", "5555"], timeout: 15)
        guard r.ok else { return r }
        try? await Task.sleep(for: .seconds(2))
        return await connect(address: "\(ip):5555")
    }
}

/// Friendly names for packages, since adb can't read app labels without extra tools.
enum AppLabels {
    static let known: [String: String] = [
        "com.android.chrome": "Chrome",
        "com.google.android.youtube": "YouTube",
        "com.google.android.gm": "Gmail",
        "com.google.android.apps.maps": "Maps",
        "com.google.android.apps.photos": "Photos",
        "com.google.android.apps.docs": "Drive",
        "com.google.android.apps.docs.editors.docs": "Docs",
        "com.google.android.apps.docs.editors.sheets": "Sheets",
        "com.google.android.apps.docs.editors.slides": "Slides",
        "com.google.android.calendar": "Calendar",
        "com.google.android.calculator": "Calculator",
        "com.google.android.deskclock": "Clock",
        "com.google.android.contacts": "Contacts",
        "com.google.android.dialer": "Phone",
        "com.google.android.apps.messaging": "Messages",
        "com.google.android.keep": "Keep",
        "com.google.android.GoogleCamera": "Camera",
        "com.google.android.apps.nbu.files": "Files",
        "com.google.android.documentsui": "Files",
        "com.android.settings": "Settings",
        "com.android.vending": "Play Store",
        "com.whatsapp": "WhatsApp",
        "com.instagram.android": "Instagram",
        "com.instagram.barcelona": "Threads",
        "com.facebook.katana": "Facebook",
        "com.spotify.music": "Spotify",
        "com.netflix.mediaclient": "Netflix",
        "com.microsoft.teams": "Teams",
        "com.microsoft.office.outlook": "Outlook",
        "com.slack": "Slack",
        "org.telegram.messenger": "Telegram",
        "com.twitter.android": "X",
    ]

    private static let noise: Set<String> = ["com", "org", "net", "android", "google", "apps", "app", "mobile", "client", "mediaclient"]

    static func label(for package: String) -> String {
        if let name = known[package] { return name }
        let pieces = package.split(separator: ".").map(String.init)
        let meaningful = pieces.last { !noise.contains($0.lowercased()) } ?? pieces.last ?? package
        return meaningful.prefix(1).uppercased() + meaningful.dropFirst()
    }
}
