import SwiftUI
import JarvisCore

/// Privacy, hardware, Model Factory, companion pairing, owner roles and backup.
struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var hw: HardwareMonitor
    @State private var airplane = true
    @State private var companionHost = ""
    @State private var companionPort = "8080"
    @State private var downloadHost = ""
    @State private var ownerRolesText = ""
    @State private var message: String?
    @State private var importModelID: String?
    @State private var expectedHash = ""
    @State private var audit: [String] = []

    init() { _hw = ObservedObject(wrappedValue: HardwareMonitor()) }

    var body: some View {
        Form {
            Section("Privacy") {
                Toggle("Airplane mode (block all network use)", isOn: $airplane).onChange(of: airplane) { _, v in model.gate.setAirplaneMode(v) }
                Text("JARVIS never sends work to cloud AI. Network use is limited to a companion you pair on your own private network and downloads you explicitly authorise.").font(.caption).foregroundStyle(.secondary)
                HStack { TextField("Authorise download host", text: $downloadHost).textInputAutocapitalization(.never)
                    Button("Allow") { model.gate.authoriseDownload(host: downloadHost); message = "Downloads authorised from \(downloadHost) until revoked."; downloadHost = "" }.disabled(downloadHost.isEmpty) }
                Button("Revoke all download authorisations") { model.gate.revokeDownloads(); message = "Revoked." }
                DisclosureGroup("Network audit log (\(audit.count))") { ForEach(audit, id: \.self) { Text($0).font(.caption2.monospaced()) } }
                    .onAppear { audit = (try? model.gate.allowedHostsLog()) ?? [] }
            }
            Section("Device") {
                Text(hw.summary).font(.caption)
                Picker("Production mode", selection: Binding(get: { model.mode }, set: { model.setMode($0) })) {
                    Text("ECO").tag(ProductionMode.eco); Text("STUDIO").tag(ProductionMode.studio); Text("CINEMATIC").tag(ProductionMode.cinematic)
                }.pickerStyle(.segmented)
                let eff = hw.profile.effectiveMode(requested: model.mode)
                if eff != model.mode { Text("Running as \(eff.rawValue.uppercased()) because of thermal/power state.").font(.caption).foregroundStyle(Theme.warn) }
                Text("Language model: \(model.llmStatus)").font(.caption)
            }
            Section("Model Factory") {
                ForEach(model.models.catalogue) { m in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(m.displayName).font(.subheadline)
                            Spacer()
                            Text(m.builtIn ? (model.models.isAvailable(m, on: hw.profile) ? "built-in ✓" : "unavailable") : (model.models.installedURL(m.id) != nil ? "installed ✓" : "not installed"))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Text("\(m.tasks.map(\.rawValue).joined(separator: ", ")) · \(m.runtime.rawValue) · peak \(m.peakMemoryBytes >> 20) MB · \(m.license)").font(.caption2)
                        if !m.notes.isEmpty { Text(m.notes).font(.caption2).foregroundStyle(.secondary) }
                        if !m.builtIn && m.runtime != .companion { Button("Import weights from Files…") { importModelID = m.id }.font(.caption) }
                    }
                }
                if importModelID != nil { TextField("Expected SHA-256 (required)", text: $expectedHash).font(.caption.monospaced()).textInputAutocapitalization(.never) }
            }
            Section("Companion computer (optional, private network only)") {
                TextField("Host (e.g. 192.168.1.20 or studio-mac.local)", text: $companionHost).textInputAutocapitalization(.never)
                TextField("Port", text: $companionPort).keyboardType(.numberPad)
                Button("Pair & use its local language model") { pair() }.disabled(companionHost.isEmpty)
                Text("The companion must run an OpenAI-compatible server (e.g. llama.cpp server) on your own computer. Public hosts are refused.").font(.caption2).foregroundStyle(.secondary)
            }
            Section("Owner") {
                TextField("Roles you perform (comma-separated)", text: $ownerRolesText).onSubmit {
                    model.ownerRoles = ownerRolesText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }.filter { !$0.isEmpty }
                    message = "Owner roles: \(model.ownerRoles.joined(separator: ", "))"
                }
                Button("Back up project database now") {
                    let url = model.store.rootDirectory.appendingPathComponent("Backups/manual-\(Int(Date().timeIntervalSince1970)).sqlite")
                    do { try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try model.store.backup(to: url); message = "Backup saved on device: \(url.lastPathComponent)" }
                    catch { message = "Backup failed: \(error)" }
                }
                Text("All data lives in this app's sandbox and is excluded from iCloud backup.").font(.caption2).foregroundStyle(.secondary)
            }
            if let message { Text(message).font(.caption).foregroundStyle(Theme.glow) }
            Section("About") { Text("J.A.R.V.I.S. AI HOLLYWOOD STUDIOS V0.1.0 — The Hollywood Genesis Update\nZMF Hollywood Studios").font(.caption) }
        }
        .scrollContentBackground(.hidden).background(Theme.background)
        .navigationTitle("Settings")
        .onAppear { airplane = model.gate.airplaneMode; ownerRolesText = model.ownerRoles.joined(separator: ", ") }
        .fileImporter(isPresented: Binding(get: { importModelID != nil && !expectedHash.isEmpty }, set: { if !$0 { importModelID = nil } }), allowedContentTypes: [.data, .item]) { r in
            guard let id = importModelID, case .success(let url) = r else { return }
            let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
            do { try model.models.installFromFile(modelID: id, file: url, expectedSHA256: expectedHash, freeDiskBytes: hw.profile.freeDiskBytes); message = "Installed \(id) (hash verified)." }
            catch { message = "Install refused: \(error)" }
            importModelID = nil; expectedHash = ""
        }
    }

    private func pair() {
        do {
            try model.gate.pairCompanion(host: companionHost)
            model.gate.setAirplaneMode(false); airplane = false
            model.assistant.llm = CompanionLLM(host: companionHost, port: Int(companionPort) ?? 8080, gate: model.gate)
            model.llmStatus = "Companion LLM at \(companionHost) (private network)"
            message = "Paired. Airplane mode is off so JARVIS can reach your companion only."
        } catch { message = "Refused: \(error) — only private-network hosts can be paired." }
    }
}
