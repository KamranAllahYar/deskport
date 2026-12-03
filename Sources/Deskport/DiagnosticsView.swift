import SwiftUI
import AppKit

struct DiagnosticsView: View {
    @EnvironmentObject private var model: AppModel

    private var sessionLog: [String] {
        guard let serial = model.selectedSerial else { return [] }
        return model.sessions[serial]?.log ?? []
    }

    var body: some View {
        Form {
            Section("Tools") {
                LabeledContent("adb") {
                    VStack(alignment: .trailing) {
                        Text(model.toolchain.adb == nil ? "Not found" : (model.toolchain.adbIsBundled ? "Bundled with Deskport" : model.toolchain.adb!.path))
                        if !model.adbVersion.isEmpty { Text(model.adbVersion).font(.caption).foregroundStyle(.secondary) }
                    }
                    .textSelection(.enabled)
                }
                LabeledContent("scrcpy") {
                    VStack(alignment: .trailing) {
                        Text(model.toolchain.scrcpy == nil ? "Not found" : (model.toolchain.scrcpyIsBundled ? "Bundled with Deskport" : model.toolchain.scrcpy!.path))
                        if !model.scrcpyVersion.isEmpty { Text(model.scrcpyVersion).font(.caption).foregroundStyle(.secondary) }
                    }
                    .textSelection(.enabled)
                }
                HStack {
                    Button("Find tools again") { model.relocateTools() }
                    Button("Restart adb") { Task { await model.restartADB() } }
                }
            }

            if let serial = model.selectedSerial, let info = model.info[serial] {
                Section("Selected phone") {
                    LabeledContent("adb serial", value: serial)
                    LabeledContent("Model", value: "\(info.manufacturer) \(info.model)")
                    LabeledContent("Android", value: "\(info.androidVersion) (SDK \(info.sdk))")
                    LabeledContent("Wi-Fi address", value: info.wifiIP ?? "—")
                    LabeledContent("Freeform windows", value: info.supportsFreeform ? "Supported" : "Not reported")
                    ForEach(DesktopMode.settings, id: \.self) { key in
                        LabeledContent(key, value: info.desktopSettings[key] ?? "?")
                            .font(.system(.body, design: .monospaced))
                    }
                }
            }

            Section {
                LogView(lines: model.activity.map {
                    "\($0.date.formatted(date: .omitted, time: .standard))  \($0.isError ? "⚠︎ " : "")\($0.text)"
                })
            } header: {
                Text("Activity")
            }

            Section {
                LogView(lines: sessionLog)
            } header: {
                HStack {
                    Text("Desktop session output")
                    Spacer()
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(sessionLog.joined(separator: "\n"), forType: .string)
                    }
                    .disabled(sessionLog.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Diagnostics")
    }
}

private struct LogView: View {
    let lines: [String]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if lines.isEmpty {
                        Text("Nothing yet.").foregroundStyle(.secondary)
                    }
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        Text(line)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(index)
                    }
                }
            }
            .frame(minHeight: 120, maxHeight: 220)
            .onChange(of: lines.count) { _, count in
                if count > 0 { proxy.scrollTo(count - 1, anchor: .bottom) }
            }
        }
    }
}
