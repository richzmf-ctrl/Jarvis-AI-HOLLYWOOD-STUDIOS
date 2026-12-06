import SwiftUI
import AVKit
import JarvisCore

/// Per-shot compositing: owner take + optional digital co-star layer + virtual-set plate.
/// Uses Vision person segmentation (or chroma key for green-screen takes) and Core Image in JarvisVideoCompositor.
struct VFXView: View {
    @EnvironmentObject var model: AppModel
    @State private var busy: String?
    @State private var message: String?
    @State private var preview: URL?
    @State private var layerPickFor: ShotPlan?

    var pid: String { model.selectedProjectID ?? "" }
    var shots: [ShotPlan] { ((try? model.store.all(ShotPlan.self, projectID: pid)) ?? []).sorted { ($0.sceneNumber, $0.shot) < ($1.sceneNumber, $1.shot) } }
    var takes: [Take] { (try? model.store.all(Take.self, projectID: pid)) ?? [] }
    var assets: [String: MediaAsset] { Dictionary(uniqueKeysWithValues: ((try? model.store.all(MediaAsset.self, projectID: pid)) ?? []).map { ($0.id, $0) }) }

    var body: some View {
        List {
            if let message { Text(message).font(.caption).foregroundStyle(Theme.glow) }
            ForEach(shots) { shot in
                let best = FirstCutAssembler.bestTake(takes.filter { $0.sceneNumber == shot.sceneNumber && $0.shot == shot.shot })
                let layer = assets.values.first { $0.tags.contains("costar") && $0.tags.contains("shot:\(shot.id)") }
                let comp = assets.values.filter { $0.kind == .render && $0.tags.contains("shot:\(shot.id)") }.max { $0.createdAt < $1.createdAt }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("\(shot.sceneNumber)\(shot.shot) · \(shot.framing)").font(.headline)
                        Spacer()
                        if comp != nil { Label("Composited", systemImage: "checkmark.seal").foregroundStyle(.green).font(.caption) }
                    }
                    Text(shot.description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    if !shot.digitalPerformers.isEmpty {
                        Text("Digital: \(shot.digitalPerformers.joined(separator: ", ")) — layer \(layer == nil ? "missing" : "imported")").font(.caption2)
                            .foregroundStyle(layer == nil ? Theme.warn : .green)
                    }
                    if !shot.needsVFX.isEmpty { Text("VFX: \(shot.needsVFX.joined(separator: ", "))").font(.caption2) }
                    HStack {
                        Text(best.map { "Take \($0.slate)" } ?? "No take recorded").font(.caption2)
                        Spacer()
                        if !shot.digitalPerformers.isEmpty { Button("Import co-star layer") { layerPickFor = shot }.font(.caption) }
                        if let best, let a = assets[best.assetID] {
                            Button(busy == shot.id ? "Rendering…" : "Composite") { composite(shot, take: a, layer: layer) }
                                .disabled(busy != nil).jarvisButton()
                        }
                        if let comp, let url = try? model.store.url(for: comp) { Button("Play") { preview = url }.font(.caption) }
                    }
                }.listRowBackground(Theme.panel)
            }
            if shots.isEmpty { Text("No shot list yet. Begin production in JARVIS to generate shots.").foregroundStyle(.secondary) }
        }
        .scrollContentBackground(.hidden).background(Theme.background)
        .navigationTitle("VFX & Compositing")
        .sheet(item: Binding(get: { preview.map { IdentifiedURL(url: $0) } }, set: { preview = $0?.url })) { VideoPlayer(player: AVPlayer(url: $0.url)).ignoresSafeArea() }
        .fileImporter(isPresented: Binding(get: { layerPickFor != nil }, set: { if !$0 { layerPickFor = nil } }), allowedContentTypes: [.movie, .quickTimeMovie, .mpeg4Movie]) { result in
            guard let shot = layerPickFor, case .success(let url) = result else { return }
            Task {
                let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
                do { _ = try await AssetImport.file(url, project: pid, store: model.store, kind: .video, tags: ["costar", "shot:\(shot.id)"]); message = "Co-star layer imported for \(shot.sceneNumber)\(shot.shot)" }
                catch { message = "Import failed: \(error)" }
                layerPickFor = nil; model.refresh()
            }
        }
    }

    private func composite(_ shot: ShotPlan, take: MediaAsset, layer: MediaAsset?) {
        guard let fn = model.pipeline.services.composite else { message = "Compositing service unavailable"; return }
        busy = shot.id; message = "Rendering \(shot.sceneNumber)\(shot.shot) on device…"
        let store = model.store
        let layerURL = layer.flatMap { try? store.url(for: $0) }
        Task.detached {
            do {
                let out = try fn(shot, take, layerURL)
                var a = try store.ingestFile(projectID: take.projectID, at: out, kind: .render, tags: ["composite", "shot:\(shot.id)"])
                if let i = try? await MediaProbe.info(try store.url(for: a)) { a.durationSeconds = i.duration; a.width = i.width; a.height = i.height; a.frameRate = i.fps }
                a.derivedFrom = take.id; try store.save(a)
                await MainActor.run { message = "Composite saved (\(a.width ?? 0)×\(a.height ?? 0))"; busy = nil; model.refresh() }
            } catch { await MainActor.run { message = "Composite failed: \(error)"; busy = nil } }
        }
    }
}

struct IdentifiedURL: Identifiable { let url: URL; var id: String { url.path } }
