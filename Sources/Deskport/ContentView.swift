import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @ViewState private var showWireless = false

    var body: some View {
        NavigationSplitView {
            List(selection: $model.selectedSerial) {
                Section("Phones") {
                    ForEach(model.devices) { device in
                        DeviceRow(device: device, running: model.sessions[device.serial]?.isActive == true)
                            .tag(device.serial)
                    }
                }
            }
            .overlay {
                if model.devices.isEmpty && model.toolchain.isComplete {
                    ContentUnavailableView("No phone connected",
                                           systemImage: "iphone.slash",
                                           description: Text("Plug in your Android phone with USB debugging on, or add it over Wi-Fi."))
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    showWireless = true
                } label: {
                    Label("Add phone over Wi-Fi…", systemImage: "wifi")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .padding(12)
                .disabled(!model.toolchain.isComplete)
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 250)
        } detail: {
            if !model.toolchain.isComplete {
                SetupView()
            } else if let device = model.selectedDevice {
                DeviceDetailView(device: device)
                    .id(device.serial)
            } else {
                WelcomeView(showWireless: $showWireless)
            }
        }
        .toolbar {
            ToolbarItem {
                Button { openWindow(id: "diagnostics") } label: {
                    Label("Diagnostics", systemImage: "stethoscope")
                }
                .help("Diagnostics and logs")
            }
        }
        .sheet(isPresented: $showWireless) {
            WirelessSheet()
                .environmentObject(model)
        }
    }
}

struct DeviceRow: View {
    let device: ADBDevice
    let running: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: device.isWireless ? "wifi" : "cable.connector")
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.displayName).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if running {
                Image(systemName: "display").foregroundStyle(.green).help("Desktop is open")
            }
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        switch device.state {
        case .device: return device.isWireless ? "Wi-Fi" : "USB"
        case .unauthorized: return "Waiting for permission"
        case .offline: return "Offline"
        case .other: return "Unavailable"
        }
    }
}

struct WelcomeView: View {
    @Binding var showWireless: Bool

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "rectangle.on.rectangle")
                .font(.system(size: 54, weight: .light))
                .foregroundStyle(.tint)
            Text("Use your Android phone as a desktop")
                .font(.title2.weight(.semibold))
            VStack(alignment: .leading, spacing: 10) {
                Step(number: 1, text: "On the phone, open Settings › About phone and tap Build number seven times.")
                Step(number: 2, text: "In Settings › System › Developer options, turn on USB debugging (and Wireless debugging for Wi-Fi).")
                Step(number: 3, text: "Plug the phone in and tap Allow, or add it over Wi-Fi.")
            }
            .frame(maxWidth: 440)
            Button("Add phone over Wi-Fi…") { showWireless = true }
                .controlSize(.large)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct Step: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .frame(width: 20, height: 20)
                .background(Circle().fill(.tint.opacity(0.15)))
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SetupView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "shippingbox")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(.secondary)
            Text("Deskport needs adb and scrcpy").font(.title2.weight(.semibold))
            Text("These free, open-source tools do the phone connection and video streaming. Install them with Homebrew, then check again.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 440)
            GroupBox {
                Text("brew install scrcpy\nbrew install --cask android-platform-tools")
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(6)
            }
            HStack(spacing: 24) {
                ToolStatus(name: "adb", url: model.toolchain.adb)
                ToolStatus(name: "scrcpy", url: model.toolchain.scrcpy)
            }
            Button("Check again") { model.relocateTools() }
                .controlSize(.large)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ToolStatus: View {
    let name: String
    let url: URL?

    var body: some View {
        Label(name, systemImage: url == nil ? "xmark.circle.fill" : "checkmark.circle.fill")
            .foregroundStyle(url == nil ? .red : .green)
            .help(url?.path ?? "Not found")
    }
}
