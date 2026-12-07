import SwiftUI
import JarvisCore

enum Packs {
    static let catalogURL = URL(string: "https://raw.githubusercontent.com/richzmf-ctrl/Jarvis-AI-HOLLYWOOD-STUDIOS/claude/jarvis-hollywood-studios-ri5pdo/packs/catalog.json")!
    static var root: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Packs", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u
    }
    static func manager(_ model: AppModel) -> PackManager {
        PackManager(store: model.store, forge: model.forge, root: root, appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.0")
    }
}

/// J.A.R.V.I.S. upgrades: install capability packs, or ask for an ability and let J.A.R.V.I.S. work out how to get it.
struct UpgradesView: View {
    @EnvironmentObject var model: AppModel
    @State private var catalog: PackCatalog?
    @State private var installed: [InstalledPack] = []
    @State private var allowDownload = false
    @State private var status = ""
    @State private var request = "Add a volcano island world with lava and smoke"
    @State private var answer = ""

    var body: some View {
        ScreenScaffold(title: "J.A.R.V.I.S. Upgrades") {
            Card(title: "Ask J.A.R.V.I.S. for a new ability") {
                TextField("What should J.A.R.V.I.S. learn?", text: $request, axis: .vertical)
                Button("Upgrade J.A.R.V.I.S.") { ask() }.jarvisButton()
                if !answer.isEmpty { Text(answer).font(.caption) }
                Text("Packs add data (skills, worlds, presets, models). New native code needs an app update from the cloud builder — J.A.R.V.I.S. tells you when.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Card(title: "Pack catalog") {
                Toggle("Allow downloads from raw.githubusercontent.com", isOn: $allowDownload)
                Button("Check for packs") { loadCatalog() }.jarvisButton(false).disabled(!allowDownload)
                ForEach(catalog?.packs ?? [], id: \.id) { p in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(p.title) · v\(p.version)").font(.subheadline.weight(.semibold))
                        Text("\(p.summary) · \(p.files.count) files · \(ByteCountFormatter.string(fromByteCount: Int64(p.totalBytes), countStyle: .file)) · \(p.license)").font(.caption2)
                        Button(installed.contains { $0.id == p.id } ? "Reinstall" : "Install & verify") { install(p) }.font(.caption).disabled(!allowDownload)
                    }
                }
                if !status.isEmpty { Text(status).font(.caption) }
            }
            Card(title: "Installed (\(installed.count))") {
                ForEach(installed, id: \.id) { p in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(p.pack.title).font(.caption.weight(.semibold))
                            Text("by \(p.pack.author) · v\(p.pack.version)").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Remove") { try? Packs.manager(model).uninstall(p.id); reload() }.font(.caption)
                    }
                }
            }
        }
        .onAppear { reload() }
    }

    private func reload() { installed = (try? Packs.manager(model).installed()) ?? [] }

    private func loadCatalog() {
        status = "Checking…"
        model.gate.authoriseDownload(host: "raw.githubusercontent.com")
        Task {
            defer { model.gate.revokeDownloads() }
            do {
                try model.gate.require(host: "raw.githubusercontent.com", purpose: .authorisedDownload)
                let (d, _) = try await URLSession.shared.data(from: Packs.catalogURL)
                catalog = try JSONDecoder().decode(PackCatalog.self, from: d); status = "\(catalog?.packs.count ?? 0) packs available"
            } catch { status = "Catalog unavailable: \(error.localizedDescription)" }
        }
    }

    private func install(_ p: CapabilityPack) {
        status = "Downloading \(p.title)…"
        model.gate.authoriseDownload(host: "raw.githubusercontent.com")
        Task.detached {
            do {
                var contents: [String: Data] = [:]
                for f in p.files { if let s = f.url, let u = URL(string: s) { contents[f.path] = try await URLSession.shared.data(from: u).0 } }
                let rec = try await MainActor.run { try Packs.manager(model).install(p, contents: contents) }
                await MainActor.run { status = "Installed \(rec.pack.title) — checksums verified"; model.gate.revokeDownloads(); reload() }
            } catch { await MainActor.run { status = "Install failed: \(error)"; model.gate.revokeDownloads() } }
        }
    }

    private func ask() {
        let text = request.lowercased()
        let worldWords = ["world", "scene", "place", "location", "environment", "island", "planet", "city", "forest", "castle", "village", "cave"]
        if worldWords.contains(where: text.contains) {
            answer = "Planning a new world…"
            Task {
                var r = await WorldDirector.plan(prompt: request, cast: [], model: LocalModels.bestLanguageModel()); r.sanitise()
                let keys = request.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count > 3 }
                let title = String(request.prefix(40))
                do {
                    let rec = try Packs.manager(model).authorWorldTemplate(title: title, keywords: keys, recipe: r)
                    answer = "J.A.R.V.I.S. created and installed “\(rec.pack.title)” (\(r.terrain.rawValue), \(r.effects.map(\.kind.rawValue).joined(separator: ", "))). Use it from Worlds by describing it."
                    reload()
                } catch { answer = "Could not save the new world: \(error)" }
            }
            return
        }
        let capability = text.contains("tornado") ? "vfx.tornado" : (text.contains("photoreal") && (text.contains("full body") || text.contains("full-body")) ? "video.generate.photoreal.fullbody" : "custom." + text.filter { $0.isLetter }.prefix(24))
        switch UpgradeAdvisor.resolve(capability: capability, forge: model.forge, catalog: catalog, canCompose: false) {
        case .available(let s): answer = "Already available: \(s)."
        case .installPack(let id): answer = "Pack “\(id)” provides this — install it from the catalog below."
        case .composeWithSkillForge: answer = "J.A.R.V.I.S. can build this in Skill Forge from existing tools."
        case .needsHardware(let why): answer = why
        case .needsAppUpdate(let why): answer = why
        }
    }
}
