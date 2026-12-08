import SwiftUI
import SwiftData
import PhotosUI
import AVKit

struct TrainingProgram: Identifiable, Hashable {
    let id: String
    let name: String
    let category: SceneCategory
    let brief: String

    static let all: [TrainingProgram] = [
        .init(id: "emotional", name: "Emotional acting", category: .emotionalMoment, brief: "Hold a close-up while a memory lands. 20 seconds."),
        .init(id: "crying", name: "Crying performance", category: .emotionalMoment, brief: "Build from composure to tears without forcing it."),
        .init(id: "anger", name: "Anger & confrontation", category: .dramaticConfrontation, brief: "Two-hander: one line, three intensities."),
        .init(id: "joy", name: "Happiness & laughter", category: .comedy, brief: "Genuine laugh into a smile that lingers."),
        .init(id: "romance", name: "Romantic dialogue", category: .romanticDialogue, brief: "Say the thing you've been avoiding, softly."),
        .init(id: "monologue", name: "Dramatic monologue", category: .monologue, brief: "60-second monologue to camera."),
        .init(id: "comedy", name: "Comedy timing", category: .comedy, brief: "Deadpan reaction, then the beat."),
        .init(id: "walking", name: "Natural walking", category: .conversation, brief: "Walk-and-talk toward camera."),
        .init(id: "running", name: "Running", category: .sportsCompetition, brief: "Tracking run, 10 seconds."),
        .init(id: "sports", name: "Sports performance", category: .sportsCompetition, brief: "Warm-up routine, athlete focus."),
        .init(id: "swimming", name: "Swimming reference", category: .sportsCompetition, brief: "Film real swimming reference: starts, strokes, turns."),
        .init(id: "fight", name: "Fight choreography (safe reference)", category: .action, brief: "Slow, safe, rehearsed movement reference only."),
        .init(id: "faces", name: "Facial expressions", category: .emotionalMoment, brief: "Six expressions, two seconds each."),
        .init(id: "audition", name: "Camera audition", category: .monologue, brief: "Slate, profile turns, short read."),
        .init(id: "pronunciation", name: "Voice pronunciation", category: .conversation, brief: "Read the pronunciation dictionary lines."),
        .init(id: "whisper", name: "Whispering", category: .romanticDialogue, brief: "Intimate whispered exchange."),
        .init(id: "exchange", name: "Dialogue exchanges", category: .conversation, brief: "Fast back-and-forth with a partner."),
        .init(id: "multi", name: "Multi-actor rehearsal", category: .conversation, brief: "Three-hander blocking rehearsal."),
    ]
}

struct ActingAcademyView: View {
    @Bindable var actor: DigitalActor
    @Environment(\.modelContext) private var context
    @Query private var studios: [Studio]
    @State private var program: TrainingProgram?
    @State private var pickerItem: PhotosPickerItem?
    @State private var capturing = false
    @State private var pending: (url: URL, report: QualityReport)?
    @State private var analysing = false
    @State private var playURL: URL?

    var rehearsals: [CareerEvent] { actor.careerEvents.filter { $0.mediaFile != nil }.sorted { $0.date < $1.date } }

    var body: some View {
        List {
            Section { Text("Film or import a real rehearsal take. J.A.R.V.I.S. measures it (sharpness, exposure, face presence, identity consistency against approved references). Only takes you approve earn XP.").font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
            Section("Programs") {
                ForEach(TrainingProgram.all) { p in
                    Button { program = p } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(p.name).foregroundStyle(.white)
                                Text(p.brief).font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                            }
                            Spacer()
                            if program == p { Image(systemName: "checkmark").foregroundStyle(ZMF.gold) }
                        }
                    }
                }
            }
            if let program {
                Section("Rehearse: \(program.name)") {
                    Button { capturing = true } label: { Label("Film rehearsal with camera", systemImage: "video") }
                    PhotosPicker(selection: $pickerItem, matching: .videos) { Label("Import rehearsal footage", systemImage: "film") }
                    if analysing { ProgressView("Measuring take…") }
                    if let pending {
                        QualityReportView(report: pending.report)
                        HStack {
                            Button("Approve take") { approve(program, pending) }.buttonStyle(.borderedProminent).tint(ZMF.gold)
                            Button("Reject") { try? FileManager.default.removeItem(at: pending.url); self.pending = nil }.buttonStyle(.bordered)
                        }
                    }
                }
            }
            Section("Evolution timeline — compare old and new") {
                if rehearsals.isEmpty { Text("No approved rehearsals yet.").foregroundStyle(ZMF.muted) }
                ForEach(rehearsals) { e in
                    Button { playURL = MediaStore.url(e.mediaFile) } label: {
                        HStack {
                            VideoThumbnail(file: e.mediaFile).frame(width: 90, height: 54).clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading) {
                                Text(e.title).font(ZMF.label(12)).foregroundStyle(.white)
                                Text("\(e.date.formatted(date: .abbreviated, time: .omitted)) · measured \(e.measuredQuality >= 0 ? "\(Int(e.measuredQuality * 100))%" : "—") · +\(e.xp) XP").font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                            }
                        }
                    }
                }
                if rehearsals.count >= 2, let first = rehearsals.first, let last = rehearsals.last, first.measuredQuality >= 0, last.measuredQuality >= 0 {
                    Text(String(format: "Measured change first → latest: %+.0f pts", (last.measuredQuality - first.measuredQuality) * 100))
                        .font(ZMF.label(12)).foregroundStyle(last.measuredQuality >= first.measuredQuality ? ZMF.success : ZMF.warning)
                }
            }
        }
        .zmfScreen()
        .navigationTitle("Acting Academy")
        .fullScreenCover(isPresented: $capturing) { CameraCapture(mode: .video, onVideo: { url in measure(url) }).ignoresSafeArea() }
        .fullScreenCover(item: Binding(get: { playURL.map { IdentifiedURL(url: $0) } }, set: { playURL = $0?.url })) { item in
            FullScreenPlayer(url: item.url).overlay(alignment: .topTrailing) { Button { playURL = nil } label: { Image(systemName: "xmark.circle.fill").font(.title) }.padding() }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task { if let movie = try? await item.loadTransferable(type: MovieFile.self) { measure(movie.url) }; pickerItem = nil }
        }
    }

    private func measure(_ url: URL) {
        analysing = true
        Task {
            let ref = QualityAnalyzer.referenceImage(for: actor)
            let report = await QualityAnalyzer.analyze(videoURL: url, reference: ref)
            pending = (url, report)
            analysing = false
        }
    }

    private func approve(_ program: TrainingProgram, _ take: (url: URL, report: QualityReport)) {
        let award = CareerEngine.grant(to: actor, activity: .rehearsal, category: program.category, approved: true,
                                       screenSeconds: take.report.durationSeconds, productionTitle: "ZMF Acting Academy", context: context, studio: studios.first)
        if let e = actor.careerEvents.max(by: { $0.date < $1.date }) {
            e.mediaFile = MediaStore.relative(take.url)
            e.measuredQuality = take.report.overall
            e.title = "Rehearsal: \(program.name)"
        }
        // Actor Evolution Engine: keep the best-measured frame as a new approved reference.
        if take.report.faceDetected, take.report.overall > 0.55, ConsentGuard.check(actor, for: .training).allowed {
            Task {
                let gen = AVAssetImageGenerator(asset: AVURLAsset(url: take.url))
                gen.appliesPreferredTrackTransform = true
                if let cg = try? await gen.image(at: CMTime(seconds: take.report.durationSeconds / 2, preferredTimescale: 600)).image,
                   let f = MediaStore.saveJPEG(UIImage(cgImage: cg)) {
                    let r = ActorReference(kind: .approvedFrame, fileName: f)
                    r.approved = true
                    r.measuredSharpness = take.report.sharpness
                    r.faceDetected = true
                    r.note = "From approved rehearsal: \(program.name)"
                    r.actor = actor
                    context.insert(r)
                }
            }
        }
        pending = nil
        Haptics.success()
        _ = award
    }
}

struct IdentifiedURL: Identifiable { let url: URL; var id: String { url.path } }

struct QualityReportView: View {
    let report: QualityReport
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("MEASURED QUALITY \(Int(report.overall * 100))%").font(ZMF.caps(11)).tracking(1.2).foregroundStyle(ZMF.gold)
            LabeledValue(label: "Sharpness", value: "\(Int(report.sharpness * 100))%")
            LabeledValue(label: "Exposure", value: "\(Int(report.exposure * 100))%")
            LabeledValue(label: "Face", value: report.faceDetected ? "Detected (\(Int(report.faceConfidence * 100))%)" : "Not detected")
            LabeledValue(label: "Identity consistency", value: report.identityConsistency.map { "\(Int($0 * 100))%" } ?? "No reference")
            ForEach(report.notes, id: \.self) { Text("• " + $0).font(ZMF.label(11)).foregroundStyle(ZMF.warning) }
        }
    }
}
