import SwiftUI

/// Pair and connect a phone over Wi-Fi using Android's Wireless debugging:
/// by QR code (recommended), by 6-digit pairing code, or by address.
struct WirelessSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    enum QRState: Equatable {
        case waiting
        case pairing(String)
        case connecting
        case done(String)
        case failed(String)
    }

    @ViewState private var services: [MDNSService] = []
    @ViewState private var scanning = false
    @ViewState private var qr = QRPairing.make()
    @ViewState private var qrState: QRState = .waiting
    @ViewState private var pairAddress = ""
    @ViewState private var pairCode = ""
    @ViewState private var connectAddress = ""
    @ViewState private var working = false
    @ViewState private var message: (text: String, ok: Bool)?

    /// Services shown in the list: everything except the one our QR code is pairing.
    private var listedServices: [MDNSService] {
        services.filter { $0.name != qr.serviceName }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Add phone over Wi-Fi").font(.title2.weight(.semibold))
                Spacer()
                if scanning { ProgressView().controlSize(.small) }
            }
            .padding([.horizontal, .top], 20)

            Form {
                qrSection

                Section("Found on your network") {
                    if listedServices.isEmpty {
                        Text(scanning ? "Looking for phones…" : "No other phones found. Keep the Wireless debugging screen open on the phone.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(listedServices) { service in
                        LabeledContent {
                            switch service.kind {
                            case .pairing:
                                Button("Use for pairing") { pairAddress = service.address }
                            case .connect, .legacy:
                                Button("Connect") { Task { await connectTo(service.address) } }
                                    .disabled(working)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(service.kind == .pairing ? "Ready to pair" : "Paired phone")
                                Text("\(service.address) · \(service.name)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section {
                    TextField("Address and port", text: $pairAddress, prompt: Text("192.168.1.20:37123"))
                    TextField("Pairing code", text: $pairCode, prompt: Text("6-digit code"))
                    HStack {
                        Spacer()
                        Button("Pair") { Task { await pair() } }
                            .disabled(working || pairAddress.isEmpty || pairCode.count < 6)
                    }
                } header: {
                    Text("Or pair with a 6-digit code")
                } footer: {
                    Text("On the phone, tap “Pair device with pairing code” and enter the address and code it shows.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("Connect to a paired phone") {
                    TextField("Address and port", text: $connectAddress,
                              prompt: Text("Shown on the Wireless debugging screen, e.g. 192.168.1.20:41375"))
                    HStack {
                        Spacer()
                        Button("Connect") { Task { await connectTo(connectAddress) } }
                            .disabled(working || connectAddress.isEmpty)
                    }
                }

                if let message {
                    Section {
                        StatusLabel(ok: message.ok, title: message.ok ? "Done" : "That didn't work", detail: message.text)
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 560, height: 720)
        .task { await scanLoop() }
    }

    // MARK: QR code

    private var qrSection: some View {
        Section {
            HStack(alignment: .top, spacing: 18) {
                Group {
                    if let image = qr.image() {
                        Image(decorative: image, scale: 2)
                            .interpolation(.none)
                    } else {
                        Image(systemName: "qrcode").font(.system(size: 120))
                    }
                }
                .frame(width: 200, height: 200)
                .background(.white, in: RoundedRectangle(cornerRadius: 10))
                .opacity(qrState == .waiting ? 1 : 0.35)
                .accessibilityLabel("QR code for pairing")

                VStack(alignment: .leading, spacing: 10) {
                    Step(number: 1, text: "Put the phone and this Mac on the same Wi-Fi network.")
                    Step(number: 2, text: "On the phone open Settings › System › Developer options › Wireless debugging.")
                    Step(number: 3, text: "Tap “Pair device with QR code” and scan this code.")
                    qrStatus
                        .padding(.top, 4)
                }
            }
            .padding(.vertical, 6)
        } header: {
            Text("Pair with QR code")
        }
    }

    @ViewBuilder
    private var qrStatus: some View {
        switch qrState {
        case .waiting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Waiting for the phone to scan…").foregroundStyle(.secondary)
            }
        case .pairing(let address):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Found the phone at \(address). Pairing…")
            }
        case .connecting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Paired. Connecting…")
            }
        case .done(let text):
            VStack(alignment: .leading, spacing: 8) {
                StatusLabel(ok: true, title: "Phone added", detail: text)
                Button("Pair another phone") { newCode() }
            }
        case .failed(let text):
            VStack(alignment: .leading, spacing: 8) {
                StatusLabel(ok: false, title: "Pairing failed", detail: text)
                Button("Try again with a new code") { newCode() }
            }
        }
    }

    private func newCode() {
        qr = QRPairing.make()
        qrState = .waiting
    }

    // MARK: Discovery

    private func scanLoop() async {
        while !Task.isCancelled {
            scanning = true
            services = await model.discover()
            scanning = false

            if qrState == .waiting,
               let target = services.first(where: { $0.kind == .pairing && $0.name == qr.serviceName }) {
                await pairWithQR(target)
            }
            if pairAddress.isEmpty, let pairing = listedServices.first(where: { $0.kind == .pairing }) {
                pairAddress = pairing.address
            }
            // Poll quickly while a QR code is waiting to be scanned.
            try? await Task.sleep(for: .seconds(qrState == .waiting ? 1.5 : 3))
        }
    }

    private func pairWithQR(_ service: MDNSService) async {
        qrState = .pairing(service.address)
        guard let r = await model.pair(address: service.address, code: qr.password) else { return }
        guard r.ok, r.stdout.contains("Successfully") else {
            qrState = .failed(r.combined.isEmpty ? "The phone didn't accept the pairing. Try again." : r.combined)
            return
        }

        // adb usually connects to a newly paired phone on its own; otherwise connect explicitly.
        qrState = .connecting
        let host = String(service.address.split(separator: ":").first ?? "")
        for _ in 0..<12 {
            services = await model.discover()
            if let connect = services.first(where: { $0.kind == .connect && $0.address.hasPrefix(host + ":") }) {
                let alreadyConnected = model.devices.contains {
                    $0.state == .device && ($0.serial.hasPrefix(connect.name) || $0.serial == connect.address)
                }
                if !alreadyConnected { _ = await model.connect(address: connect.address) }
                await model.refresh()
                if let device = model.devices.first(where: { $0.serial.hasPrefix(connect.name) || $0.serial == connect.address }) {
                    model.selectedSerial = device.serial
                    qrState = .done("\(device.displayName) is connected over Wi-Fi.")
                } else {
                    qrState = .done("Paired with the phone at \(connect.address).")
                }
                return
            }
            try? await Task.sleep(for: .seconds(1))
        }
        qrState = .done("Paired. If the phone doesn't appear, keep Wireless debugging open and use Connect below.")
    }

    // MARK: Manual pairing / connecting

    private func pair() async {
        working = true; defer { working = false }
        let code = pairCode.filter(\.isNumber)
        guard let r = await model.pair(address: pairAddress.trimmingCharacters(in: .whitespaces), code: code) else { return }
        if r.ok && r.stdout.contains("Successfully") {
            message = ("Paired. Deskport will now connect to the phone.", true)
            pairCode = ""
            // After pairing, the phone advertises a connect service; connect to it automatically.
            try? await Task.sleep(for: .seconds(2))
            services = await model.discover()
            if let host = pairAddress.split(separator: ":").first,
               let target = services.first(where: { $0.kind == .connect && $0.address.hasPrefix(host + ":") }) {
                await connectTo(target.address)
            }
        } else {
            message = (r.combined.isEmpty ? "Check the address and code, then try again." : r.combined, false)
        }
    }

    private func connectTo(_ address: String) async {
        working = true; defer { working = false }
        guard let r = await model.connect(address: address.trimmingCharacters(in: .whitespaces)) else { return }
        if r.stdout.contains("connected to") {
            message = ("Connected to \(address).", true)
        } else {
            message = (r.combined.isEmpty ? "Could not reach the phone." : r.combined, false)
        }
    }
}
