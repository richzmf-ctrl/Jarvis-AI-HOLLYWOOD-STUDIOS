import SwiftUI
import AVKit
import JarvisCore

/// Non-linear editor over the stored First Cut: trim, split, move, delete, transitions, titles,
/// subtitles, undo/redo. Every change is saved as a new revision (record history keeps prior versions).
struct EditingView: View {
    @EnvironmentObject var model: AppModel
    @State private var editor: TimelineEditor?
    @State private var selected: String?
    @State private var playhead: Double = 0
    @State private var zoom: Double = 40          // points per second
    @State private var titleText = ""
    @State private var message: String?
    @State private var preview: URL?
    @State private var rendering = false

    var pid: String { model.selectedProjectID ?? "" }

    var body: some View {
        VStack(spacing: 8) {
            if let ed = editor {
                header(ed.timeline)
                ScrollView(.horizontal) {
                    ZStack(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(ed.timeline.tracks) { track in
                                ZStack(alignment: .leading) {
                                    Rectangle().fill(Theme.panel).frame(width: max(400, ed.timeline.duration * zoom + 80), height: 44)
                                    Text(track.name).font(.caption2).foregroundStyle(.secondary).padding(.leading, 4)
                                    ForEach(track.clips) { c in
                                        RoundedRectangle(cornerRadius: 4)
                                            .fill(color(track.kind).opacity(selected == c.id ? 0.95 : 0.6))
                                            .overlay(Text(c.text ?? c.label).font(.caption2).lineLimit(1).padding(2), alignment: .leading)
                                            .overlay(alignment: .leading) { if c.transitionIn != nil { Image(systemName: "rectangle.righthalf.inset.filled").font(.caption2) } }
                                            .frame(width: max(4, c.duration * zoom), height: 38)
                                            .offset(x: c.start * zoom)
                                            .onTapGesture { selected = c.id }
                                    }
                                }
                            }
                        }
                        Rectangle().fill(.red).frame(width: 2).offset(x: playhead * zoom)
                    }.padding(.horizontal)
                }.frame(height: CGFloat(ed.timeline.tracks.count) * 48)
                Slider(value: $playhead, in: 0...max(0.1, ed.timeline.duration)).padding(.horizontal)
                Text(String(format: "Playhead %.2f s / %.2f s · rev %d", playhead, ed.timeline.duration, ed.timeline.revision)).font(.caption.monospaced())
                tools(ed)
                if let message { Text(message).font(.caption).foregroundStyle(Theme.glow) }
                Spacer()
            } else {
                ContentUnavailableView("No First Cut yet", systemImage: "timeline.selection",
                                       description: Text("Record takes, then run the production pipeline to assemble the first cut."))
            }
        }
        .background(Theme.background)
        .navigationTitle("Editing")
        .onAppear(perform: load)
        .onChange(of: model.selectedProjectID) { _, _ in load() }
        .sheet(item: Binding(get: { preview.map { IdentifiedURL(url: $0) } }, set: { preview = $0?.url })) { VideoPlayer(player: AVPlayer(url: $0.url)).ignoresSafeArea() }
    }

    private func header(_ t: Timeline) -> some View {
        HStack {
            Text(t.name).font(.headline)
            Spacer()
            Button { apply { try $0.undo() } } label: { Image(systemName: "arrow.uturn.backward") }
            Button { apply { try $0.redo() } } label: { Image(systemName: "arrow.uturn.forward") }
            Stepper("Zoom", value: $zoom, in: 10...200, step: 10).labelsHidden()
            Button(rendering ? "Rendering…" : "Preview") { renderPreview() }.disabled(rendering).jarvisButton(false)
            Button("Approve cut") { approve() }.jarvisButton()
        }.padding(.horizontal)
    }

    @ViewBuilder private func tools(_ ed: TimelineEditor) -> some View {
        let clip = ed.timeline.tracks.flatMap { $0.clips }.first { $0.id == selected }
        VStack(spacing: 6) {
            HStack {
                Button("Split at playhead") { if let c = clip { apply { selected = try $0.split(c.id, at: playhead) } } }.disabled(clip == nil)
                Button("Trim in +½s") { if let c = clip { apply { try $0.trim(c.id, newIn: c.sourceIn + 0.5) } } }.disabled(clip == nil)
                Button("Trim out −½s") { if let c = clip { apply { try $0.trim(c.id, newOut: c.sourceOut - 0.5) } } }.disabled(clip == nil)
            }
            HStack {
                Button("Move to playhead") { if let c = clip { apply { try $0.move(c.id, to: playhead) } } }.disabled(clip == nil)
                Button("Ripple delete") { if let c = clip { apply { try $0.delete(c.id, ripple: true) }; selected = nil } }.disabled(clip == nil)
                Menu("Transition") {
                    ForEach([Clip.Transition.Kind.crossDissolve, .fadeThroughBlack, .dipToWhite], id: \.self) { k in
                        Button(k.rawValue) { if let c = clip { apply { try $0.setTransition(c.id, .init(kind: k, duration: 0.75)) } } }
                    }
                    Button("None") { if let c = clip { apply { try $0.setTransition(c.id, nil) } } }
                }.disabled(clip == nil)
                Button("Close gaps") { apply { try $0.closeGaps(track: "V1") } }
            }
            HStack {
                TextField("Title or subtitle text", text: $titleText).textFieldStyle(.roundedBorder)
                Button("Title") { let t = titleText; apply { try $0.addTitle(t, start: playhead, duration: 3) }; titleText = "" }.disabled(titleText.isEmpty)
                Button("Subtitle") { let t = titleText; apply { try $0.addSubtitle(t, start: playhead, duration: 2.5) }; titleText = "" }.disabled(titleText.isEmpty)
            }
        }.buttonStyle(.bordered).font(.caption).padding(.horizontal)
    }

    private func color(_ k: TrackKind) -> Color {
        switch k { case .video: return Theme.electric; case .audio: return .green; case .title: return .purple; case .subtitle: return .yellow }
    }

    private func load() {
        editor = ((try? model.store.all(Timeline.self, projectID: pid)) ?? []).first { $0.name == "First Cut" }.map { TimelineEditor($0) }
    }

    private func apply(_ change: (TimelineEditor) throws -> Void) {
        guard let ed = editor else { return }
        do { try change(ed); try model.store.save(ed.timeline); message = nil; editor = ed }
        catch { message = "\(error)" }
    }

    private func approve() {
        do {
            try model.store.save(ProductionDocument(projectID: pid, docType: "cut-approval", title: "Cut approval",
                                                    body: "APPROVED by owner in Editing at \(Date()) (timeline revision \(editor?.timeline.revision ?? 0))", generatedBy: "owner"))
            message = "Cut approved. Resume the production job to export."
            model.refresh()
        } catch { message = "\(error)" }
    }

    private func renderPreview() {
        guard let tl = editor?.timeline else { return }
        rendering = true
        let store = model.store
        Task {
            do {
                var media: [String: String] = [:]
                for a in try store.all(MediaAsset.self, projectID: pid) { media[a.id] = try store.url(for: a).path }
                let out = FileManager.default.temporaryDirectory.appendingPathComponent("preview-\(tl.revision).mp4")
                try? FileManager.default.removeItem(at: out)
                preview = try await TimelineRenderer.render(RenderPackage(timeline: tl, settings: ExportSettings(resolution: .p720, codec: .h264, frameRate: tl.frameRate), media: media, outputName: "preview"), to: out)
            } catch { message = "Preview failed: \(error)" }
            rendering = false
        }
    }
}
