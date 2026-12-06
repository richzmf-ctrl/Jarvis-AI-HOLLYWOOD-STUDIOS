import SwiftUI
import AVKit
import JarvisCore

/// Exports the First Cut at 720p / 1080p / 4K in H.264, HEVC or ProRes using AVFoundation.
/// Every export is labelled honestly: upscaled or unverified sources are never labelled native.
struct ExportsView: View {
    @EnvironmentObject var model: AppModel
    @State private var resolution: ExportSettings.Resolution = .p1080
    @State private var codec: ExportSettings.Codec = .hevc
    @State private var frameRate: Double = 24
    @State private var exporting = false
    @State private var message: String?
    @State private var preview: URL?
    @State private var share: URL?
    var pid: String { model.selectedProjectID ?? "" }
    var exports: [MediaAsset] { ((try? model.store.all(MediaAsset.self, projectID: pid)) ?? []).filter { $0.kind == .export }.sorted { $0.createdAt > $1.createdAt } }

    var body: some View {
        List {
            Section("New export") {
                Picker("Resolution", selection: $resolution) { ForEach(ExportSettings.Resolution.allCases, id: \.self) { Text($0.rawValue) } }
                Picker("Codec", selection: $codec) { ForEach(ExportSettings.Codec.allCases, id: \.self) { Text($0.rawValue) } }
                Picker("Frame rate", selection: $frameRate) { ForEach(ExportSettings.supportedFrameRates, id: \.self) { Text(String(format: "%g fps", $0)) } }
                Button(exporting ? "Exporting…" : "Export First Cut") { export() }.disabled(exporting).jarvisButton()
                if let message { Text(message).font(.caption).foregroundStyle(Theme.glow) }
            }.listRowBackground(Theme.panel)
            Section("Exports on this device") {
                if exports.isEmpty { Text("None yet").foregroundStyle(.secondary) }
                ForEach(exports) { a in
                    VStack(alignment: .leading) {
                        Text(a.originalFilename).font(.subheadline)
                        Text("\(a.width ?? 0)×\(a.height ?? 0) · \(String(format: "%.1f s", a.durationSeconds ?? 0)) · \(ByteCountFormatter.string(fromByteCount: a.byteSize, countStyle: .file))").font(.caption2)
                        Text(a.tags.first { $0.contains("ative") || $0.contains("upscaled") || $0.contains("verified") } ?? "").font(.caption2).foregroundStyle(Theme.warn)
                        HStack {
                            Button("Play") { preview = try? model.store.url(for: a) }
                            Button("Share / Save to Files") { share = try? model.store.url(for: a) }
                        }.font(.caption).buttonStyle(.bordered)
                    }
                }
            }.listRowBackground(Theme.panel)
        }
        .scrollContentBackground(.hidden).background(Theme.background)
        .navigationTitle("Exports")
        .sheet(item: Binding(get: { preview.map { IdentifiedURL(url: $0) } }, set: { preview = $0?.url })) { VideoPlayer(player: AVPlayer(url: $0.url)).ignoresSafeArea() }
        .sheet(item: Binding(get: { share.map { IdentifiedURL(url: $0) } }, set: { share = $0?.url })) { ShareSheet(items: [$0.url]) }
    }

    private func export() {
        guard let tl = ((try? model.store.all(Timeline.self, projectID: pid)) ?? []).first(where: { $0.name == "First Cut" }) else { message = "No First Cut to export yet."; return }
        exporting = true; message = "Rendering on device…"
        let store = model.store, settings = ExportSettings(resolution: resolution, codec: codec, frameRate: frameRate)
        Task {
            do {
                let assets = try store.all(MediaAsset.self, projectID: pid)
                var media: [String: String] = [:]; for a in assets { media[a.id] = try store.url(for: a).path }
                let used = Set(tl.tracks.filter { $0.kind == .video }.flatMap { $0.clips }.compactMap { $0.assetID })
                var heights: [Int?] = []
                for var a in assets where used.contains(a.id) {
                    if a.height == nil, let i = try? await MediaProbe.info(try store.url(for: a)) { a.width = i.width; a.height = i.height; try store.save(a) }
                    heights.append(a.height)
                }
                let label = settings.nativeness(sourceHeights: heights).label
                let ext = (codec == .proRes422 || codec == .proRes4444) ? "mov" : "mp4"
                let name = "\(tl.name.replacingOccurrences(of: " ", with: "-"))-\(resolution.rawValue)-\(codec.rawValue.replacingOccurrences(of: " ", with: "")).\(ext)"
                let out = FileManager.default.temporaryDirectory.appendingPathComponent(name)
                try? FileManager.default.removeItem(at: out)
                let start = Date()
                let file = try await TimelineRenderer.render(RenderPackage(timeline: tl, settings: settings, media: media, outputName: name), to: out)
                var a = try store.ingestFile(projectID: pid, at: file, kind: .export, tags: ["export", label])
                let i = try await MediaProbe.info(try store.url(for: a))
                a.durationSeconds = i.duration; a.width = i.width; a.height = i.height; a.frameRate = i.fps; try store.save(a)
                try? FileManager.default.removeItem(at: file)
                message = "Exported \(i.width)×\(i.height) in \(Int(Date().timeIntervalSince(start))) s — \(label)"
            } catch { message = "Export failed: \(error)" }
            exporting = false; model.refresh()
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
