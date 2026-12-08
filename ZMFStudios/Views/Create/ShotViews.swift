import SwiftUI
import SwiftData
import PhotosUI
import AVKit

struct SceneBoardView: View {
    @Bindable var production: Production
    @Environment(\.modelContext) private var context
    @Environment(JarvisDirector.self) private var jarvis
    @Query private var wardrobe: [WardrobeItem]
    @State private var filming = false
    @State private var filmProgress = 0.0
    @State private var filmStatus: String?
    var body: some View {
        List {
            Section {
                let shots = production.allShots
                LabeledValue(label: "Shots", value: "\(shots.count)")
                LabeledValue(label: "Live-action approved", value: "\(shots.filter { $0.approvedTake?.kind.isLiveAction == true }.count)")
                LabeledValue(label: "Virtual production renders", value: "\(shots.filter { s in !s.takes.contains { $0.kind.isLiveAction } && s.takes.contains { $0.kind == .virtualProduction } }.count)")
                LabeledValue(label: "Motion previews only", value: "\(shots.filter { $0.approvedTake == nil && $0.takes.contains { $0.kind == .motionPreview } }.count)")
                Button("Plan shots for unplanned scenes") { _ = ShotPlanner.planProduction(production, context: context, wardrobe: wardrobe) }
                Button(filming ? "Filming…" : "Film all unfilmed shots on the virtual stage") { film(production.sortedEpisodes.flatMap(\.sortedScenes)) }
                    .disabled(filming || shots.isEmpty)
                if filming { ProgressView(value: filmProgress).tint(ZMF.gold) }
                if let filmStatus { Text(filmStatus).font(ZMF.label(11)).foregroundStyle(ZMF.muted) }
                Text("Virtual production films each shot with its cast characters on a generated or CGI set, with VFX, SFX and dialogue — labelled renders, not photoreal footage. Live-action takes come from your camera or imported footage; ZMF never labels renders or previews as filmed footage.").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
            }
            ForEach(production.sortedEpisodes) { ep in
                ForEach(ep.sortedScenes) { scene in
                    Section("\(ep.code) Sc.\(scene.number) · \(scene.heading)") {
                        if ShotPlanner.isSwimming(scene) { Label("Swimming scene — demanding (water, motion, contact). Extra review required.", systemImage: "drop.triangle").font(ZMF.label(11)).foregroundStyle(ZMF.warning) }
                        if !scene.shots.isEmpty {
                            Button { film([scene]) } label: { Label("Film scene \(scene.number) on the virtual stage", systemImage: "film.stack") }
                                .font(ZMF.label(12)).foregroundStyle(ZMF.gold).disabled(filming)
                        }
                        ForEach(scene.sortedShots) { shot in
                            NavigationLink { ShotDetailView(shot: shot, production: production) } label: { ShotRow(shot: shot) }
                        }
                    }
                }
            }
        }
        .zmfScreen().navigationTitle("Scenes & Shots")
    }

    private func film(_ scenes: [SceneItem]) {
        filming = true; filmProgress = 0; filmStatus = nil
        Task {
            var count = 0
            do {
                for (i, scene) in scenes.enumerated() {
                    let r = try await VirtualProductionStudio.filmScene(scene, production: production, jarvis: jarvis, context: context) { f, s in
                        Task { @MainActor in filmProgress = (Double(i) + f) / Double(max(1, scenes.count)); filmStatus = s }
                    }
                    count += r.count
                }
                filmStatus = count == 0 ? "Every shot already has footage or a render." : "Filmed \(count) shot(s) on the virtual stage. Review and approve takes in each shot."
                if count > 0 { Haptics.success() }
            } catch {
                filmStatus = "Stopped after \(count) shot(s): \(error.localizedDescription)"
            }
            filming = false
        }
    }
}

struct ShotRow: View {
    let shot: Shot
    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let t = shot.approvedTake ?? shot.takes.last { VideoThumbnail(file: t.mediaFile) }
                else { StoredImage(file: shot.storyboardFile, placeholder: "camera.viewfinder") }
            }
            .frame(width: 80, height: 45).clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text("\(shot.code) · \(shot.type.rawValue)").font(ZMF.label(12)).foregroundStyle(.white)
                Text(shot.dialogue.isEmpty ? shot.action : "“\(shot.dialogue)”").font(ZMF.label(10)).foregroundStyle(ZMF.muted).lineLimit(2)
            }
            Spacer()
            StatusPill(text: shot.approvedTake != nil ? "Approved" : shot.shotStatus.rawValue,
                       color: shot.approvedTake?.kind.isLiveAction == true ? ZMF.success : (shot.takes.isEmpty ? ZMF.muted : ZMF.warning))
        }
    }
}

/// Quality Control Theater for one shot: storyboard, takes, measurements, approval and director notes.
struct ShotDetailView: View {
    @Bindable var shot: Shot
    let production: Production
    @Environment(\.modelContext) private var context
    @Environment(JarvisDirector.self) private var jarvis
    @Query private var studios: [Studio]
    @Query private var actors: [DigitalActor]
    @State private var capturing = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var status: String?
    @State private var busy = false
    @State private var note = ""
    @State private var playing: Take?
    @State private var filmingShot = false
    @State private var vfxTake: Take?

    var body: some View {
        List {
            Section("Shot") {
                LabeledValue(label: "Code", value: shot.code)
                Picker("Type", selection: Binding(get: { shot.type }, set: { shot.shotType = $0.rawValue; shot.lens = $0.lens })) { ForEach(ShotType.allCases) { Text($0.rawValue).tag($0) } }
                LabeledValue(label: "Lens (simulated)", value: shot.lens)
                TextField("Camera direction", text: $shot.cameraDirection, axis: .vertical)
                TextField("Lighting", text: $shot.lighting, axis: .vertical)
                TextField("Action", text: $shot.action, axis: .vertical)
                TextField("Dialogue", text: $shot.dialogue, axis: .vertical)
                TextField("Wardrobe", text: $shot.wardrobeNote, axis: .vertical)
                LabeledValue(label: "Actors", value: shot.actorNames.joined(separator: ", "))
                LabeledValue(label: "Intended", value: String(format: "%.1f s", shot.intendedSeconds))
                LabeledValue(label: "Seed", value: "\(shot.seed)")
            }
            Section("Storyboard (local image model)") {
                if shot.storyboardFile != nil { StoredImage(file: shot.storyboardFile, contentMode: .fit).frame(maxHeight: 220) }
                Button(busy ? "Working…" : "Generate storyboard frame") { storyboard() }.disabled(busy)
                Button("Render motion preview (labelled, not footage)") { motionPreview() }.disabled(busy || shot.storyboardFile == nil)
            }
            Section("Virtual production") {
                Button { filmingShot = true } label: { Label("Film this shot with the cast", systemImage: "video.badge.waveform") }
                Text("Renders \(shot.actorNames.isEmpty ? "the set" : shot.actorNames.joined(separator: ", ")) on a generated or CGI set with camera move, VFX, SFX and dialogue. Labelled as a render, never as live action.")
                    .font(ZMF.label(10)).foregroundStyle(ZMF.muted)
            }
            Section("Takes") {
                Button { capturing = true } label: { Label("Film take with camera", systemImage: "video") }
                PhotosPicker(selection: $pickerItem, matching: .videos) { Label("Import live-action footage", systemImage: "film") }
                ForEach(shot.takes.sorted { $0.number < $1.number }) { t in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Button { playing = t } label: { VideoThumbnail(file: t.mediaFile).frame(width: 110, height: 62).clipShape(RoundedRectangle(cornerRadius: 8)) }.buttonStyle(.plain)
                            VStack(alignment: .leading) {
                                Text("Take \(t.number)").foregroundStyle(.white)
                                StatusPill(text: t.kind.rawValue, color: t.kind.isLiveAction ? ZMF.success : (t.kind == .virtualProduction ? ZMF.gold : ZMF.warning))
                                if t.approved { StatusPill(text: "Approved", color: ZMF.gold) }
                            }
                        }
                        if let q = t.quality { QualityReportView(report: q) }
                        if t.kind.isLiveAction {
                            HStack {
                                Text("In \(String(format: "%.1f", t.inPoint))s")
                                Slider(value: Binding(get: { t.inPoint }, set: { t.inPoint = min($0, max(0, t.outPoint - 0.5)) }), in: 0...max(0.5, t.quality?.durationSeconds ?? 10))
                            }.font(ZMF.label(10))
                            HStack {
                                Text("Out \(String(format: "%.1f", t.outPoint))s")
                                Slider(value: Binding(get: { t.outPoint }, set: { t.outPoint = max($0, t.inPoint + 0.5) }), in: 0...max(0.5, t.quality?.durationSeconds ?? 10))
                            }.font(ZMF.label(10))
                        }
                        HStack(spacing: 16) {
                            Button(t.approved ? "Unapprove" : "Approve") { approve(t) }
                            Button(t.blooperCandidate ? "In blooper reel ✓" : "Blooper reel") { t.blooperCandidate.toggle() }
                            if t.kind.coversShot { Button("VFX…") { vfxTake = t } }
                        }
                        .buttonStyle(.borderless).font(ZMF.label(12)).foregroundStyle(ZMF.gold)
                    }
                }
            }
            Section("Director control") {
                TextField("e.g. Make this scene more emotional / add a reaction shot / change the lighting to early morning", text: $note, axis: .vertical)
                Button("Apply direction") { Task { status = await jarvis.applyDirectorNote(note, to: shot, context: context); note = "" } }.disabled(note.isEmpty)
            }
            if let status { Section { Text(status).font(ZMF.label(12)).foregroundStyle(ZMF.muted) } }
        }
        .zmfScreen().navigationTitle(shot.code)
        .sheet(isPresented: $filmingShot) { FilmShotSheet(shot: shot, production: production) }
        .sheet(item: $vfxTake) { t in FootageVFXSheet(take: t, shot: shot) }
        .fullScreenCover(isPresented: $capturing) { CameraCapture(mode: .video, onVideo: { addTake($0, kind: .filmedFootage) }).ignoresSafeArea() }
        .fullScreenCover(item: $playing) { t in
            if let url = MediaStore.url(t.mediaFile) {
                FullScreenPlayer(url: url).overlay(alignment: .topTrailing) { Button { playing = nil } label: { Image(systemName: "xmark.circle.fill").font(.title) }.padding() }
            }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task { if let m = try? await item.loadTransferable(type: MovieFile.self) { addTake(m.url, kind: .importedFootage) }; pickerItem = nil }
        }
    }

    private var actorsInShot: [DigitalActor] {
        let cast = production.characters.filter { shot.actorNames.contains($0.name.uppercased()) }.compactMap(\.actor)
        return cast
    }

    private func addTake(_ url: URL, kind: TakeMediaKind) {
        let t = Take(number: (shot.takes.map(\.number).max() ?? 0) + 1, mediaFile: MediaStore.relative(url), kind: kind)
        t.shot = shot
        context.insert(t)
        shot.status = ShotStatus.footageReady.rawValue
        Task {
            let ref = actorsInShot.first.flatMap { QualityAnalyzer.referenceImage(for: $0) }
            var q = await QualityAnalyzer.analyze(videoURL: url, reference: ref)
            if let sc = shot.scene, ShotPlanner.isSwimming(sc) { q.notes.append("Demanding swimming shot: check water interaction and body motion manually.") }
            t.quality = q
            t.outPoint = q.durationSeconds
        }
    }

    private func approve(_ t: Take) {
        if t.approved { t.approved = false; return }
        for other in shot.takes where other !== t && other.approved { other.approved = false; other.blooperCandidate = true }
        t.approved = true
        shot.status = ShotStatus.approved.rawValue
        // XP only for real performances: live-action takes of cast actors.
        guard t.kind.isLiveAction, let scene = shot.scene else { return }
        let category = SceneCategory.classify(scene.summary + " " + scene.screenplayText)
        for a in actorsInShot where ConsentGuard.check(a, for: .likeness).allowed {
            CareerEngine.grant(to: a, activity: .sceneCompleted, category: category, approved: true,
                               screenSeconds: max(1, t.outPoint - t.inPoint), productionTitle: production.title, context: context, studio: studios.first)
            if let e = a.careerEvents.max(by: { $0.date < $1.date }) { e.measuredQuality = t.quality?.overall ?? -1 }
        }
        Haptics.success()
    }

    private func storyboard() {
        busy = true
        let byName = Dictionary(production.characters.compactMap { c in c.actor.map { (c.name.uppercased(), $0) } }, uniquingKeysWith: { a, _ in a })
        for a in byName.values where !ConsentGuard.check(a, for: .likeness).allowed {
            status = "Blocked: \(ConsentGuard.check(a, for: .likeness).reason)"; busy = false; return
        }
        Task {
            let prompt = PromptBuilder.storyboard(shot: shot, scene: shot.scene, actorsByName: byName)
            // Consistency: a single-character shot starts from that actor's approved headshot (identity anchor).
            let cast = shot.actorNames.compactMap { byName[$0.uppercased()] }
            let anchor = cast.count == 1 ? MediaStore.image(cast[0].headshotFile) : nil
            let canImg2Img = jarvis.models.diffusionModel?.operations.contains("image-to-image") ?? false
            let (img, msg) = await jarvis.generateImage(prompt: prompt, reference: canImg2Img ? anchor : nil, strength: 0.72,
                                                        seed: UInt32(truncatingIfNeeded: shot.seed), context: context)
            if let img, let f = MediaStore.saveJPEG(img) {
                shot.storyboardFile = f
                shot.modelVersion = jarvis.models.diffusionModel?.displayName ?? ""
                if shot.takes.isEmpty { shot.status = ShotStatus.storyboarded.rawValue }
            }
            status = msg
            busy = false
        }
    }

    private func motionPreview() {
        guard let img = MediaStore.image(shot.storyboardFile) else { return }
        busy = true
        Task {
            do {
                let url = try await TitleRenderer.renderMotionPreview(image: img, size: production.aspect.renderSize(height: 720), seconds: shot.intendedSeconds, label: shot.code)
                let t = Take(number: (shot.takes.map(\.number).max() ?? 0) + 1, mediaFile: MediaStore.relative(url), kind: .motionPreview)
                t.shot = shot
                t.outPoint = shot.intendedSeconds
                context.insert(t)
                if shot.approvedTake == nil { shot.status = ShotStatus.previewOnly.rawValue }
                status = "Motion preview rendered. It is labelled and will never count as live-action footage."
            } catch { status = error.localizedDescription }
            busy = false
        }
    }
}

struct ContinuityView: View {
    let production: Production
    var body: some View {
        let issues = ContinuitySupervisor.review(production: production)
        List {
            Section { Text("Production bible checks: identity/consent, wardrobe between adjacent shots, time of day, cast list, character status, repeated dialogue.").font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
            if issues.isEmpty { Text("No continuity issues found.").foregroundStyle(ZMF.success) }
            ForEach(issues) { i in
                HStack(alignment: .top) {
                    StatusPill(text: i.severity.rawValue, color: i.severity == .error ? ZMF.danger : (i.severity == .warning ? ZMF.warning : ZMF.gold))
                    VStack(alignment: .leading) {
                        Text(i.location).font(ZMF.label(11)).foregroundStyle(ZMF.gold)
                        Text(i.message).font(ZMF.label(12)).foregroundStyle(.white)
                    }
                }
            }
        }
        .zmfScreen().navigationTitle("Continuity")
    }
}
