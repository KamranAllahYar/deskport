import SwiftUI

struct DeviceDetailView: View {
    @EnvironmentObject private var model: AppModel
    let device: ADBDevice

    var body: some View {
        switch device.state {
        case .device:
            ReadyDeviceView(device: device)
        case .unauthorized:
            ContentUnavailableView {
                Label("Allow USB debugging on the phone", systemImage: "lock.iphone")
            } description: {
                Text("Unlock your phone and tap **Allow** on the “Allow USB debugging?” prompt. Tick “Always allow from this computer” to skip this next time.")
            }
        default:
            ContentUnavailableView {
                Label("Phone is offline", systemImage: "bolt.horizontal.circle")
            } description: {
                Text("Reconnect the cable or turn Wireless debugging off and on again, then try restarting adb.")
            } actions: {
                Button("Restart adb") { Task { await model.restartADB() } }
            }
        }
    }
}

private struct ReadyDeviceView: View {
    @EnvironmentObject private var model: AppModel
    let device: ADBDevice

    private var info: DeviceInfo? { model.info[device.serial] }
    private var busy: Bool { model.busy.contains(device.serial) }

    var body: some View {
        Form {
            header

            if let session = model.sessions[device.serial] {
                SessionSection(session: session, device: device)
            }

            readinessSection
            QualitySection(options: $model.options)
            connectionSection
        }
        .formStyle(.grouped)
        .navigationTitle(info?.model ?? device.displayName)
        .navigationSubtitle(info.map { "Android \($0.androidVersion)" } ?? "")
    }

    // MARK: Header with the big start button

    private var header: some View {
        Section {
            HStack(spacing: 16) {
                Image(systemName: "rectangle.on.rectangle")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(.tint)
                    .frame(width: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(info.map { "\($0.manufacturer) \($0.model)" } ?? device.displayName)
                        .font(.title3.weight(.semibold))
                    Text(detailLine).foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                startStopButton
            }
            .padding(.vertical, 6)
        }
    }

    private var detailLine: String {
        guard let info else { return "Reading phone details…" }
        var parts = ["Android \(info.androidVersion)", device.isWireless ? "Wi-Fi" : "USB"]
        if !info.screen.isEmpty { parts.append("Screen \(info.screen)") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var startStopButton: some View {
        if model.sessions[device.serial]?.isActive == true {
            Button(role: .destructive) {
                model.stopSession(serial: device.serial)
            } label: {
                Label("Close Desktop", systemImage: "stop.fill").frame(minWidth: 130)
            }
            .controlSize(.large)
        } else {
            Button {
                Task { await model.startSession(serial: device.serial) }
            } label: {
                Label("Open Desktop", systemImage: "play.fill").frame(minWidth: 130)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.return, modifiers: .command)
        }
    }

    // MARK: Readiness checklist

    private var readinessSection: some View {
        Section("Phone setup") {
            if let info {
                LabeledContent {
                    if busy {
                        ProgressView().controlSize(.small)
                    } else if info.desktopModeEnabled {
                        Button("Restore original") { Task { await model.setDesktopMode(false, serial: device.serial) } }
                    } else {
                        Button("Turn on") { Task { await model.setDesktopMode(true, serial: device.serial) } }
                            .buttonStyle(.borderedProminent)
                    }
                } label: {
                    StatusLabel(ok: info.desktopModeEnabled,
                                title: "Desktop mode",
                                detail: info.desktopModeEnabled
                                    ? "Apps open in windows you can move, resize, minimize and close."
                                    : "Needed for resizable windows. Changes four developer settings; you can restore them any time.")
                }

                LabeledContent {
                    if info.locked || !info.awake {
                        Button("Wake phone") { Task { await model.wake(serial: device.serial) } }
                    }
                } label: {
                    StatusLabel(ok: !info.locked && info.awake,
                                title: info.locked || !info.awake ? "Phone is locked" : "Phone is unlocked",
                                detail: info.locked || !info.awake
                                    ? "The desktop shows the lock screen while the phone is locked. Wake it and unlock it with your PIN or fingerprint."
                                    : "Keep it unlocked while you use the desktop.")
                }

                if !info.supportsFreeform {
                    StatusLabel(ok: false, title: "Freeform windows not reported",
                                detail: "This phone doesn't list freeform window support. The desktop may open apps full screen.")
                }
                if info.sdk > 0 && info.sdk < 35 {
                    StatusLabel(ok: false, title: "Older Android version",
                                detail: "Android's desktop windowing works best on Android 15 or later. Older versions may open apps full screen.")
                }
            } else {
                HStack { ProgressView().controlSize(.small); Text("Reading phone details…").foregroundStyle(.secondary) }
            }
        }
    }

    // MARK: Connection

    private var connectionSection: some View {
        Section("Connection") {
            if device.isWireless {
                LabeledContent("Connected over Wi-Fi", value: info?.wifiIP ?? "")
                Button("Disconnect") { Task { await model.disconnect(serial: device.serial) } }
            } else {
                LabeledContent("Connected by USB cable") {
                    if info?.wifiIP != nil {
                        Button("Switch to Wi-Fi") { Task { await model.switchToWifi(serial: device.serial) } }
                            .disabled(busy)
                    } else {
                        Text("Phone not on Wi-Fi").foregroundStyle(.secondary)
                    }
                }
                Text("Switching keeps working until the phone restarts. The phone and Mac must be on the same network.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct StatusLabel: View {
    let ok: Bool
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(ok ? .green : .orange)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Running session

private struct SessionSection: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: DesktopSession
    let device: ADBDevice
    @ViewState private var search = ""

    var body: some View {
        Section {
            switch session.phase {
            case .starting:
                HStack { ProgressView().controlSize(.small); Text("Opening the desktop…") }
            case .running(let display):
                if let info = model.info[device.serial], info.locked || !info.awake {
                    LabeledContent {
                        HStack {
                            Button("Wake phone") { Task { await model.wake(serial: device.serial) } }
                            Button("Reopen desktop") { Task { await model.reopenSession(serial: device.serial) } }
                        }
                    } label: {
                        StatusLabel(ok: false, title: "Phone locked",
                                    detail: "Unlock the phone to use the desktop. If the window stays black afterwards, reopen it.")
                    }
                } else {
                    StatusLabel(ok: true, title: "Desktop is open",
                                detail: "Use the taskbar in the Deskport window, or open an app below as a window. Drag a window by its title bar. Right-click opens menus; Shift-right-click or ⌘B goes back. Virtual display \(display).")
                }
                appLauncher
            case .ended(let error):
                if let error {
                    StatusLabel(ok: false, title: "The desktop closed", detail: error)
                } else {
                    StatusLabel(ok: true, title: "Desktop closed", detail: "Apps that were open moved back to the phone screen.")
                }
            }
        }
    }

    @ViewBuilder
    private var appLauncher: some View {
        let all = model.apps[device.serial] ?? []
        let shown = search.isEmpty ? all : all.filter {
            $0.label.localizedCaseInsensitiveContains(search) || $0.package.localizedCaseInsensitiveContains(search)
        }
        TextField("Open an app as a window", text: $search, prompt: Text("Search apps"))
        if all.isEmpty {
            HStack { ProgressView().controlSize(.small); Text("Loading apps…").foregroundStyle(.secondary) }
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                    ForEach(shown) { app in
                        Button {
                            Task { await model.launch(app, serial: device.serial) }
                        } label: {
                            VStack(spacing: 2) {
                                Text(app.label).lineLimit(1)
                                Text(app.package).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                        }
                        .help("Open \(app.package) as a window")
                    }
                }
            }
            .frame(maxHeight: 220)
        }
    }
}

// MARK: - Quality

private struct QualitySection: View {
    @Binding var options: SessionOptions

    var body: some View {
        Section {
            Picker("Resolution", selection: $options.resolution) {
                ForEach(SessionOptions.resolutions, id: \.self) { Text($0.replacingOccurrences(of: "x", with: " × ")).tag($0) }
            }
            Picker("Text size", selection: $options.dpi) {
                Text("Small (120 dpi)").tag(120)
                Text("Medium (160 dpi)").tag(160)
                Text("Large (200 dpi)").tag(200)
                Text("Extra large (240 dpi)").tag(240)
            }
            Picker("Frame rate", selection: $options.fps) {
                ForEach(SessionOptions.frameRates, id: \.self) { Text("\($0) fps").tag($0) }
            }
            Picker("Bitrate", selection: $options.bitrateMbps) {
                ForEach(SessionOptions.bitrates, id: \.self) { Text("\($0) Mbps").tag($0) }
            }
            Picker("Video codec", selection: $options.codec) {
                ForEach(SessionOptions.Codec.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Play phone audio on the Mac", isOn: $options.audio)
            Toggle("Turn off the phone's own screen", isOn: $options.turnScreenOff)
            Toggle("Open in full screen", isOn: $options.fullscreen)
            Toggle(isOn: $options.keepAwake) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep the phone from locking")
                    Text("Raises the phone's screen timeout while the desktop is open and restores it afterwards. A locked phone shows its lock screen on the desktop.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Display & quality")
        } footer: {
            Text("Changes apply the next time you open the desktop. Use lower bitrate or H.264 if Wi-Fi is choppy.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
