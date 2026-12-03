import SwiftUI

/// Pair and connect a phone over Wi-Fi using Android's Wireless debugging.
struct WirelessSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @ViewState private var services: [MDNSService] = []
    @ViewState private var scanning = false
    @ViewState private var pairAddress = ""
    @ViewState private var pairCode = ""
    @ViewState private var connectAddress = ""
    @ViewState private var working = false
    @ViewState private var message: (text: String, ok: Bool)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Add phone over Wi-Fi").font(.title2.weight(.semibold))
                Spacer()
                if scanning { ProgressView().controlSize(.small) }
            }
            .padding([.horizontal, .top], 20)

            Form {
                Section {
                    Step(number: 1, text: "Put the phone and this Mac on the same Wi-Fi network.")
                    Step(number: 2, text: "On the phone open Settings › System › Developer options › Wireless debugging and turn it on.")
                    Step(number: 3, text: "Tap “Pair device with pairing code”. Enter the address and 6-digit code below. You only need to pair once.")
                }

                Section("Found on your network") {
                    if services.isEmpty {
                        Text(scanning ? "Looking for phones…" : "No phones found yet. Keep the Wireless debugging screen open on the phone.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(services) { service in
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

                Section("Pair with code") {
                    TextField("Address and port", text: $pairAddress, prompt: Text("192.168.1.20:37123"))
                    TextField("Pairing code", text: $pairCode, prompt: Text("6-digit code"))
                    HStack {
                        Spacer()
                        Button("Pair") { Task { await pair() } }
                            .buttonStyle(.borderedProminent)
                            .disabled(working || pairAddress.isEmpty || pairCode.count < 6)
                    }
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
        .frame(width: 520, height: 640)
        .task { await scanLoop() }
    }

    private func scanLoop() async {
        while !Task.isCancelled {
            scanning = true
            services = await model.discover()
            scanning = false
            if pairAddress.isEmpty, let pairing = services.first(where: { $0.kind == .pairing }) {
                pairAddress = pairing.address
            }
            try? await Task.sleep(for: .seconds(3))
        }
    }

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
