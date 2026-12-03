import Foundation
import SwiftUI

struct ActivityEntry: Identifiable {
    let id = UUID()
    let date = Date()
    let text: String
    let isError: Bool
}

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var toolchain = Toolchain.locate()
    @Published private(set) var adbVersion = ""
    @Published private(set) var scrcpyVersion = ""

    @Published private(set) var devices: [ADBDevice] = []
    @Published var selectedSerial: String?
    @Published private(set) var info: [String: DeviceInfo] = [:]
    @Published private(set) var sessions: [String: DesktopSession] = [:]
    @Published private(set) var apps: [String: [LaunchableApp]] = [:]
    @Published private(set) var activity: [ActivityEntry] = []
    @Published private(set) var busy: Set<String> = []

    @Published var options = SessionOptions.load() {
        didSet { options.save() }
    }

    private var adb: ADB? { toolchain.adb.map(ADB.init) }
    private var pollTask: Task<Void, Never>?

    var selectedDevice: ADBDevice? { devices.first { $0.serial == selectedSerial } }

    // MARK: Lifecycle

    func start() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            await self?.loadVersions()
            await self?.adb?.startServer()
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    func relocateTools() {
        toolchain = Toolchain.locate()
        Task { await loadVersions() }
    }

    private func loadVersions() async {
        adbVersion = await adb?.version() ?? ""
        if let scrcpy = toolchain.scrcpy {
            let r = await Shell.run(scrcpy, ["--version"], timeout: 10)
            scrcpyVersion = r.stdout.split(separator: "\n").first.map(String.init) ?? ""
        } else {
            scrcpyVersion = ""
        }
    }

    func refresh() async {
        guard let adb else { return }
        let list = await adb.devices()
        if list != devices { devices = list }
        if selectedSerial == nil || !list.contains(where: { $0.serial == selectedSerial }) {
            selectedSerial = list.first(where: { $0.state == .device })?.serial ?? list.first?.serial
        }
        if let device = selectedDevice, device.state == .device, let fresh = await adb.info(device.serial) {
            if info[device.serial] != fresh { info[device.serial] = fresh }
            // A previous run may have quit with the screen timeout raised or the desktop display left on.
            if sessions[device.serial]?.isActive != true {
                await restorePhone(serial: device.serial, hardwareSerial: fresh.hardwareSerial)
            }
        }
    }

    // MARK: Keep awake

    private func timeoutKey(_ hardwareSerial: String) -> String { "savedScreenTimeout.\(hardwareSerial)" }

    /// Raises the phone's screen timeout so it doesn't lock (and black out the desktop) mid-session.
    private func raiseScreenTimeout(serial: String, hardwareSerial: String) async {
        guard let adb, !hardwareSerial.isEmpty else { return }
        let key = timeoutKey(hardwareSerial)
        if UserDefaults.standard.string(forKey: key) == nil {
            let current = await adb.shell(serial, "settings get system screen_off_timeout").stdout
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard Int(current) != nil else { return }
            UserDefaults.standard.set(current, forKey: key)
        }
        _ = await adb.shell(serial, "settings put system screen_off_timeout 2147483647")
    }

    private func restoreScreenTimeout(serial: String, hardwareSerial: String) async {
        guard let adb, !hardwareSerial.isEmpty else { return }
        let key = timeoutKey(hardwareSerial)
        guard let saved = UserDefaults.standard.string(forKey: key) else { return }
        let r = await adb.shell(serial, "settings put system screen_off_timeout \(saved)")
        if r.ok {
            UserDefaults.standard.removeObject(forKey: key)
            log("Restored the phone's screen timeout.")
        }
    }

    // MARK: Desktop display

    private func overlayKey(_ hardwareSerial: String) -> String { "savedOverlayDisplays.\(hardwareSerial)" }

    /// Remembers the phone's own overlay display setting (normally unset) before Deskport replaces it.
    private func saveOverlayDisplays(serial: String, hardwareSerial: String) async {
        guard let adb, !hardwareSerial.isEmpty else { return }
        let key = overlayKey(hardwareSerial)
        guard UserDefaults.standard.string(forKey: key) == nil else { return }
        UserDefaults.standard.set(await adb.overlayDisplays(serial), forKey: key)
    }

    /// Removes Deskport's desktop display; apps that were on it move to the phone screen.
    private func restoreOverlayDisplays(serial: String, hardwareSerial: String) async {
        guard let adb, !hardwareSerial.isEmpty else { return }
        let key = overlayKey(hardwareSerial)
        guard let saved = UserDefaults.standard.string(forKey: key) else { return }
        if await adb.setOverlayDisplays(serial, saved).ok {
            UserDefaults.standard.removeObject(forKey: key)
            log("Removed the desktop display from the phone.")
        }
    }

    /// Puts back everything a session changed on the phone.
    private func restorePhone(serial: String, hardwareSerial: String) async {
        await restoreOverlayDisplays(serial: serial, hardwareSerial: hardwareSerial)
        await restoreScreenTimeout(serial: serial, hardwareSerial: hardwareSerial)
    }

    // MARK: Desktop mode settings

    private func originalsKey(_ info: DeviceInfo) -> String { "originalSettings.\(info.hardwareSerial)" }

    func setDesktopMode(_ enabled: Bool, serial: String) async {
        guard let adb, let current = info[serial] else { return }
        busy.insert(serial); defer { busy.remove(serial) }
        let key = originalsKey(current)

        if enabled {
            if UserDefaults.standard.dictionary(forKey: key) == nil {
                UserDefaults.standard.set(current.desktopSettings, forKey: key)
            }
            for setting in DesktopMode.settings {
                let r = await adb.putSetting(serial, setting, "1")
                if !r.ok { log("Could not set \(setting): \(r.combined)", error: true) }
            }
            log("Turned on desktop mode on \(current.model).")
        } else {
            let saved = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
            for setting in DesktopMode.settings {
                _ = await adb.putSetting(serial, setting, saved[setting] ?? "0")
            }
            UserDefaults.standard.removeObject(forKey: key)
            log("Restored the original desktop settings on \(current.model).")
        }
        await refresh()
    }

    // MARK: Sessions

    func startSession(serial: String) async {
        guard let adb else { return }
        if let existing = sessions[serial], existing.isActive { return }
        let name = info[serial]?.model ?? selectedDevice?.displayName ?? serial

        await adb.wake(serial)
        let hardwareSerial = info[serial]?.hardwareSerial ?? ""
        if options.keepAwake {
            await raiseScreenTimeout(serial: serial, hardwareSerial: hardwareSerial)
        }

        // Register the session first so refresh() doesn't clean up the display while it's created.
        let session = DesktopSession(serial: serial)
        session.onEnd = { [weak self] in
            Task { await self?.restorePhone(serial: serial, hardwareSerial: hardwareSerial) }
        }
        sessions[serial] = session

        await saveOverlayDisplays(serial: serial, hardwareSerial: hardwareSerial)
        switch await adb.createDesktopDisplay(serial, resolution: options.resolution, dpi: options.dpi) {
        case .failure(let error):
            log(error.message, error: true)
            session.fail(error.message)
            return
        case .success(let displayID):
            session.start(toolchain: toolchain, options: options, displayID: displayID, title: "Deskport — \(name)")
            log("Started a \(options.resolution) desktop for \(name) on display \(displayID).")
        }
        if apps[serial] == nil { await loadApps(serial: serial) }
    }

    var hasActiveSessions: Bool { sessions.values.contains { $0.isActive } }

    /// Stops every desktop and restores screen timeouts; used when the app quits.
    func shutdown() async {
        for (serial, session) in sessions where session.isActive {
            session.onEnd = nil
            session.stop()
            for _ in 0..<30 where session.isActive { try? await Task.sleep(for: .milliseconds(100)) }
            if let hardwareSerial = info[serial]?.hardwareSerial {
                await restorePhone(serial: serial, hardwareSerial: hardwareSerial)
            }
        }
    }

    func stopSession(serial: String) {
        sessions[serial]?.stop()
    }

    /// Closes and reopens the desktop window, e.g. after changing quality settings.
    func reopenSession(serial: String) async {
        if let session = sessions[serial], session.isActive {
            session.onEnd = nil   // keep the desktop display and raised screen timeout for the new session
            session.stop()
            for _ in 0..<40 where session.isActive { try? await Task.sleep(for: .milliseconds(100)) }
        }
        await startSession(serial: serial)
    }

    func wake(serial: String) async {
        await adb?.wake(serial)
        await refresh()
    }

    func loadApps(serial: String) async {
        guard let adb else { return }
        async let launchable = adb.launchableApps(serial)
        async let names = appNames(serial: serial)
        let labels = await names
        apps[serial] = await launchable
            .map { app in var app = app; app.name = labels[app.package]; return app }
            .sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
    }

    /// Real app names from `scrcpy --list-apps` (adb alone can't read labels).
    /// Output lines look like: " * Calculator                     com.google.android.calculator"
    private func appNames(serial: String) async -> [String: String] {
        guard let scrcpy = toolchain.scrcpy else { return [:] }
        let r = await Shell.run(scrcpy, ["-s", serial, "--list-apps"],
                                environment: toolchain.scrcpyEnvironment, timeout: 30)
        var names: [String: String] = [:]
        for line in (r.stdout + "\n" + r.stderr).split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("* ") || trimmed.hasPrefix("- ") else { continue }
            let body = trimmed.dropFirst(2)
            guard let split = body.lastIndex(of: " ") else { continue }
            let label = body[..<split].trimmingCharacters(in: .whitespaces)
            let package = body[body.index(after: split)...].trimmingCharacters(in: .whitespaces)
            if !label.isEmpty && package.contains(".") { names[package] = label }
        }
        return names
    }

    func launch(_ app: LaunchableApp, serial: String) async {
        guard let adb, let display = sessions[serial]?.displayID else { return }
        let r = await adb.launch(serial, component: app.component, display: display)
        if r.ok && !r.combined.contains("Error") {
            log("Opened \(app.label).")
        } else {
            log("Could not open \(app.label): \(r.combined)", error: true)
        }
    }

    // MARK: Wireless

    func discover() async -> [MDNSService] {
        await adb?.mdnsServices() ?? []
    }

    @discardableResult
    func pair(address: String, code: String) async -> CommandResult? {
        guard let adb else { return nil }
        let r = await adb.pair(address: address, code: code)
        log(r.ok && r.stdout.contains("Successfully") ? "Paired with \(address)." : "Pairing failed: \(r.combined)",
            error: !(r.ok && r.stdout.contains("Successfully")))
        await refresh()
        return r
    }

    @discardableResult
    func connect(address: String) async -> CommandResult? {
        guard let adb else { return nil }
        let r = await adb.connect(address: address)
        let success = r.stdout.contains("connected to")
        log(success ? "Connected to \(address)." : "Could not connect to \(address): \(r.combined)", error: !success)
        await refresh()
        return r
    }

    func disconnect(serial: String) async {
        guard let adb else { return }
        _ = await adb.disconnect(serial)
        log("Disconnected \(serial).")
        await refresh()
    }

    func switchToWifi(serial: String) async {
        guard let adb, let ip = info[serial]?.wifiIP else {
            log("The phone isn't on Wi-Fi, so it can't switch to a wireless connection.", error: true)
            return
        }
        busy.insert(serial); defer { busy.remove(serial) }
        let r = await adb.switchToWifi(serial, ip: ip)
        let success = r.stdout.contains("connected to")
        log(success ? "Now connected over Wi-Fi at \(ip):5555. You can unplug the cable."
                    : "Could not switch to Wi-Fi: \(r.combined)", error: !success)
        await refresh()
    }

    func restartADB() async {
        await adb?.restartServer()
        log("Restarted the adb server.")
        await refresh()
    }

    // MARK: Activity log

    func log(_ text: String, error: Bool = false) {
        activity.append(ActivityEntry(text: text, isError: error))
        if activity.count > 300 { activity.removeFirst(activity.count - 300) }
    }
}
