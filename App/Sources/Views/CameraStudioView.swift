import SwiftUI
import PhotosUI
import JarvisCore

struct DialogueLine: Identifiable { let id = UUID(); let speaker: String; let text: String }

struct CameraStudioView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var camera = CameraController()
    @State private var sceneNumber = 1
    @State private var shot = "A"
    @State private var countdown: Int?
    @State private var showPrompter = true
    @State private var showGuides = true
    @State private var lockFocus = false
    @State private var status: String?
    @State private var videoPick: PhotosPickerItem?
    @State private var greenScreen = false
    private let voice = VoiceSynth()

    var scenes: [SceneRecord] { ((try? model.store.all(SceneRecord.self, projectID: model.selectedProjectID ?? "")) ?? []).filter { $0.requiresLiveAction }.sorted { $0.number < $1.number } }
    var shots: [ShotPlan] { ((try? model.store.all(ShotPlan.self, projectID: model.selectedProjectID ?? "")) ?? []).filter { $0.sceneNumber == sceneNumber && !$0.liveActionPerformers.isEmpty } }
    var currentShot: ShotPlan? { shots.first { $0.shot == shot } }
    var nextTake: Int { (((try? model.store.all(Take.self, projectID: model.selectedProjectID ?? "")) ?? []).filter { $0.sceneNumber == sceneNumber && $0.shot == shot }.map { $0.takeNumber }.max() ?? 0) + 1 }

    var dialogue: [DialogueLine] {
        guard let p = model.selectedProjectID, let src = try? model.store.primaryScreenplay(projectID: p) else { return [] }
        var lines: [DialogueLine] = [], current = 0, speaker = ""
        for el in FountainParser.parse(src.extractedText).elements {
            switch el {
            case .sceneHeading: current += 1
            case .character(let n, _, _): speaker = n
            case .dialogue(let d) where current == sceneNumber: lines.append(DialogueLine(speaker: speaker, text: d))
            default: break
            }
        }
        return lines
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if camera.configured {
                CameraPreview(session: camera.session) { p in camera.focus(at: p, lock: lockFocus) }.ignoresSafeArea()
            } else { ProgressView("Starting camera…") }
            GeometryReader { geo in
                if showGuides { FramingGuides().stroke(Color.white.opacity(0.3), lineWidth: 0.5) }
                if let sh = currentShot {
                    ForEach(sh.coStarMarkers, id: \.character) { m in
                        let h = geo.size.height * m.heightFraction
                        RoundedRectangle(cornerRadius: 8).stroke(Theme.electric, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                            .frame(width: h * 0.32, height: h)
                            .position(x: geo.size.width * m.x, y: geo.size.height * m.y)
                            .overlay(Text(m.character).font(.caption2.bold()).foregroundStyle(Theme.glow).position(x: geo.size.width * m.x, y: geo.size.height * m.y - h / 2 - 10))
                        Circle().fill(Theme.warn).frame(width: 14, height: 14).position(x: geo.size.width * m.eyelineX, y: geo.size.height * m.eyelineY)
                    }
                }
            }
            VStack {
                slateBar
                if showPrompter { Teleprompter(lines: dialogue, owner: Set(model.ownerRoles)).frame(maxHeight: 140) }
                Spacer()
                if let c = countdown { Text("\(c)").font(.system(size: 96, weight: .bold)).foregroundStyle(.white).shadow(radius: 10) }
                Spacer()
                if let sh = currentShot, !sh.eyelineNote.isEmpty { Text("Eyeline: \(sh.eyelineNote)").font(.caption).padding(6).background(.black.opacity(0.6)).clipShape(Capsule()) }
                controls
            }.padding(.horizontal)
        }
        .navigationTitle("Camera")
        .toolbarBackground(.black, for: .navigationBar)
        .onAppear { camera.configure(frameRate: 24); if let first = scenes.first { sceneNumber = first.number }; shot = shots.first?.shot ?? "A" }
        .onDisappear { camera.shutdown() }
        .onChange(of: sceneNumber) { _, _ in shot = shots.first?.shot ?? "A" }
        .onChange(of: videoPick) { _, item in if let item { Task { await importTake(item) } } }
    }

    private var slateBar: some View {
        HStack(spacing: 10) {
            Picker("Scene", selection: $sceneNumber) { ForEach(scenes) { Text("Sc \($0.number)").tag($0.number) } }.pickerStyle(.menu)
            Picker("Shot", selection: $shot) { ForEach(shots) { Text("\($0.shot) \($0.framing)").tag($0.shot) } }.pickerStyle(.menu)
            Text("T\(nextTake)").font(.headline.monospaced())
            Spacer()
            AudioMeter(level: camera.audioLevel)
            if camera.isRecording { Circle().fill(.red).frame(width: 12, height: 12) }
        }.padding(8).background(.black.opacity(0.55)).clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack {
                Image(systemName: "sun.max")
                Slider(value: Binding(get: { Double(camera.exposureBias) }, set: { camera.setExposureBias(Float($0)) }), in: -2...2)
                Toggle("AF lock", isOn: $lockFocus).toggleStyle(.button)
            }
            HStack(spacing: 12) {
                Toggle("Prompter", isOn: $showPrompter).toggleStyle(.button)
                Toggle("Guides", isOn: $showGuides).toggleStyle(.button)
                Toggle("Green screen", isOn: $greenScreen).toggleStyle(.button)
                Button("Rehearse") { rehearse() }.jarvisButton(false)
                PhotosPicker(selection: $videoPick, matching: .videos) { Image(systemName: "square.and.arrow.down") }
                Button { camera.isRecording ? camera.stop() : startCountdown() } label: {
                    Circle().fill(camera.isRecording ? .red : .white).frame(width: 64, height: 64).overlay(Circle().stroke(.white, lineWidth: 3).padding(-6))
                }
            }
            if let status { Text(status).font(.caption).padding(6).background(.black.opacity(0.6)).clipShape(Capsule()) }
            if let e = camera.error { Text(e).font(.caption).foregroundStyle(.red) }
        }.padding(.bottom, 8)
    }

    private func startCountdown() {
        countdown = 3
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { t in
            guard let c = countdown else { t.invalidate(); return }
            if c <= 1 { t.invalidate(); countdown = nil; camera.start { handle($0) } } else { countdown = c - 1 }
        }
    }

    /// Reads the digital co-stars' lines aloud and leaves timed gaps for the owner's lines.
    private func rehearse() {
        Task {
            for line in dialogue {
                if model.ownerRoles.map({ $0.uppercased() }).contains(line.speaker) {
                    try? await Task.sleep(nanoseconds: UInt64(max(1.5, Double(line.text.count) / 14) * 1_000_000_000))
                } else {
                    voice.speak(line.text)
                    try? await Task.sleep(nanoseconds: UInt64(max(1.2, Double(line.text.count) / 13) * 1_000_000_000))
                }
            }
        }
    }

    private func handle(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let e): status = "Recording failed: \(e.localizedDescription)"
        case .success(let url): Task { await log(url) }
        }
    }

    private func log(_ url: URL) async {
        guard let p = model.selectedProjectID else { return }
        do {
            let a = try await AssetImport.file(url, project: p, store: model.store, kind: .video, tags: greenScreen ? ["take", "greenscreen"] : ["take"], move: true)
            let t = Take(projectID: p, sceneNumber: sceneNumber, shot: shot, takeNumber: nextTake, assetID: a.id)
            try model.store.save(t)
            status = "Saved \(t.slate) — \(String(format: "%.1f", a.durationSeconds ?? 0)) s, \(a.width ?? 0)×\(a.height ?? 0)"
            model.refresh()
        } catch { status = "Could not save take: \(error)" }
    }

    private func importTake(_ item: PhotosPickerItem) async {
        guard let p = model.selectedProjectID else { return }
        do {
            let a = try await AssetImport.movie(item, project: p, store: model.store, kind: .video, tags: greenScreen ? ["take", "greenscreen"] : ["take"])
            try model.store.save(Take(projectID: p, sceneNumber: sceneNumber, shot: shot, takeNumber: nextTake, assetID: a.id))
            status = "Imported footage as \(sceneNumber)\(shot)-T\(nextTake - 1)"; model.refresh()
        } catch { status = "Import failed: \(error)" }
        videoPick = nil
    }
}

struct FramingGuides: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        for i in 1...2 {
            p.move(to: CGPoint(x: r.width * CGFloat(i) / 3, y: 0)); p.addLine(to: CGPoint(x: r.width * CGFloat(i) / 3, y: r.height))
            p.move(to: CGPoint(x: 0, y: r.height * CGFloat(i) / 3)); p.addLine(to: CGPoint(x: r.width, y: r.height * CGFloat(i) / 3))
        }
        let scope = r.width / 2.39   // 2.39:1 frame lines
        p.addRect(CGRect(x: 0, y: (r.height - scope) / 2, width: r.width, height: scope))
        return p
    }
}

struct Teleprompter: View {
    let lines: [DialogueLine]; let owner: Set<String>
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if lines.isEmpty { Text("No dialogue in this scene.").foregroundStyle(.secondary) }
                ForEach(lines) { l in
                    let mine = owner.map { $0.uppercased() }.contains(l.speaker)
                    Text("\(l.speaker): ").bold().foregroundStyle(mine ? Theme.glow : .white.opacity(0.7)) + Text(l.text).foregroundStyle(mine ? .white : .white.opacity(0.7))
                }
            }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
        }.padding(8).background(.black.opacity(0.55)).clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

struct AudioMeter: View {
    let level: Float
    var body: some View {
        let norm = CGFloat(max(0, min(1, (level + 60) / 60)))
        ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.15)).frame(width: 70, height: 8)
            Capsule().fill(norm > 0.9 ? Color.red : (norm > 0.7 ? Color.yellow : Color.green)).frame(width: 70 * norm, height: 8)
        }
    }
}
