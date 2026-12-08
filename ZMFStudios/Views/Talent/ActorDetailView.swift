import SwiftUI
import SwiftData
import PhotosUI

struct ActorDetailView: View {
    @Bindable var actor: DigitalActor
    @Environment(\.modelContext) private var context
    @Environment(JarvisDirector.self) private var jarvis
    @State private var tab = 0
    @State private var editing = false
    @State private var candidates: [UIImage] = []
    @State private var generating = false
    @State private var genMessage: String?
    @State private var confirmRevoke = false
    @State private var refItems: [PhotosPickerItem] = []

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                hero
                Picker("", selection: $tab) {
                    Text("Passport").tag(0); Text("Skills").tag(1); Text("Career").tag(2); Text("References").tag(3)
                }
                .pickerStyle(.segmented)
                switch tab {
                case 0: passport
                case 1: skills
                case 2: career
                default: references
                }
            }
            .padding()
        }
        .zmfScreen()
        .navigationTitle(actor.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Edit") { editing = true } }
        .sheet(isPresented: $editing) { NavigationStack { ActorEditorView(actor: actor) } }
        .confirmationDialog("Revoke consent?", isPresented: $confirmRevoke) {
            Button("Revoke (keep media)", role: .destructive) { ConsentGuard.revoke(actor, deleteSourceMedia: false) }
            Button("Revoke and delete photos & recordings", role: .destructive) { ConsentGuard.revoke(actor, deleteSourceMedia: true) }
        } message: { Text("Future generation, voice synthesis, casting and export using this person will be blocked.") }
    }

    private var hero: some View {
        HStack(spacing: 14) {
            StoredImage(file: actor.headshotFile).frame(width: 110, height: 140).clipShape(RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 6) {
                Text(actor.displayName).font(ZMF.title(22)).foregroundStyle(.white)
                Text(actor.careerRank.rawValue.uppercased()).font(ZMF.caps(10)).tracking(1.5).foregroundStyle(ZMF.gold)
                Text("Career Lv \(actor.careerLevel) · \(actor.careerXP) XP").font(ZMF.label(12)).foregroundStyle(ZMF.muted)
                XPBar(fraction: CareerMath.progressToNext(xp: actor.careerXP))
                HStack {
                    NavigationLink { VoiceLabView(actor: actor) } label: { Label("Voice Lab", systemImage: "waveform") }
                    NavigationLink { ActingAcademyView(actor: actor) } label: { Label("Academy", systemImage: "graduationcap") }
                }
                .font(ZMF.label(12)).foregroundStyle(ZMF.gold)
            }
        }
    }

    private var passport: some View {
        VStack(spacing: 12) {
            GlassCard {
                VStack(alignment: .leading, spacing: 6) {
                    SectionHeader(title: "Digital Actor Passport")
                    LabeledValue(label: "Actor ID", value: actor.actorCode)
                    LabeledValue(label: "Full name", value: actor.fullName)
                    LabeledValue(label: "Creation", value: actor.mode.rawValue)
                    LabeledValue(label: "Playing age", value: actor.playingAgeText)
                    LabeledValue(label: "Height", value: "\(actor.heightCm) cm")
                    LabeledValue(label: "Genres", value: actor.specialtyGenres.joined(separator: ", "))
                    LabeledValue(label: "References", value: "\(actor.references.filter(\.approved).count) approved / \(actor.references.count)")
                    LabeledValue(label: "Voice profile", value: VoiceProfileRank.rank(for: actor.voiceSamples).rawValue)
                    LabeledValue(label: "Roles", value: "\(actor.roles.count)")
                    if !actor.biography.isEmpty { Text(actor.biography).font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
                    if !actor.appearance.isEmpty { Text("Appearance: \(actor.appearance) \(actor.hair) \(actor.build)").font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
                }
            }
            GlassCard {
                VStack(alignment: .leading, spacing: 6) {
                    SectionHeader(title: "Consent & usage permissions")
                    if let c = actor.consent {
                        LabeledValue(label: "Subject", value: c.isFictional ? "Fictional actor" : c.subjectName)
                        LabeledValue(label: "Likeness", value: c.likenessAllowed ? "Allowed" : "Blocked")
                        LabeledValue(label: "Voice synthesis", value: c.voiceSynthesisAllowed ? "Allowed" : "Blocked")
                        LabeledValue(label: "Export", value: c.exportAllowed ? "Allowed" : "Blocked")
                        LabeledValue(label: "Status", value: c.isRevoked ? "REVOKED" : "Active")
                        if !c.isFictional && !c.isRevoked {
                            Button("Revoke consent") { confirmRevoke = true }.foregroundStyle(ZMF.danger)
                        }
                    } else {
                        Text("No consent record.").foregroundStyle(ZMF.warning)
                    }
                }
            }
            GlassCard {
                VStack(alignment: .leading, spacing: 6) {
                    SectionHeader(title: "Actor memory · Prompt DNA", subtitle: "Reused in every generation for this actor")
                    TextField("e.g. soft rim light, slight smile, freckles across nose", text: $actor.promptDNA, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                    SectionHeader(title: "Digital stunt double", subtitle: "Kept separate from speaking performance data")
                    TextField("Running, swimming, dancing references…", text: $actor.stuntProfileNotes, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                    Toggle("Available for casting", isOn: $actor.available).tint(ZMF.gold)
                }
            }
            GlassCard {
                VStack(alignment: .leading, spacing: 6) {
                    SectionHeader(title: "Filmography")
                    if actor.roles.isEmpty { Text("No roles yet.").foregroundStyle(ZMF.muted) }
                    ForEach(actor.roles) { r in
                        Text("\(r.name) — \(r.production?.title ?? "") (\(r.roleType))").font(ZMF.label(13)).foregroundStyle(.white)
                    }
                }
            }
        }
    }

    private var skills: some View {
        let sw = CareerEngine.strengthsAndWeaknesses(actor)
        return VStack(spacing: 12) {
            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "15 performance skills", subtitle: "Career experience — separate from measured AI output quality")
                    ForEach(SkillDefinition.catalogue) { s in
                        let xp = actor.skillXP[s.id] ?? 0
                        HStack {
                            Image(systemName: s.symbol).foregroundStyle(ZMF.gold).frame(width: 22)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack { Text(s.name).font(ZMF.label(13)).foregroundStyle(.white); Spacer(); Text("Lv \(actor.skillLevel(s.id))").font(ZMF.label(12)).foregroundStyle(ZMF.gold) }
                                XPBar(fraction: Double(actor.skillLevel(s.id)) / 100, height: 4)
                                Text("\(xp) XP").font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                            }
                        }
                    }
                }
            }
            GlassCard {
                VStack(alignment: .leading, spacing: 6) {
                    SectionHeader(title: "Strengths"); Text(sw.strengths.map(\.name).joined(separator: " · ")).foregroundStyle(.white)
                    SectionHeader(title: "To improve"); Text(sw.weaknesses.map(\.name).joined(separator: " · ")).foregroundStyle(.white)
                    SectionHeader(title: "Recommendations")
                    ForEach(CareerEngine.recommendations(actor), id: \.self) { Text("• " + $0).font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
                }
            }
            measuredQuality
        }
    }

    private var measuredQuality: some View {
        let takes = actor.roles.flatMap { role in
            (role.production?.allShots ?? []).filter { $0.actorNames.contains(role.name.uppercased()) }.compactMap { $0.approvedTake }
        }
        let reports = takes.compactMap(\.quality).sorted { $0.measuredAt < $1.measuredAt }
        let firstHalf = reports.prefix(reports.count / 2).map(\.overall)
        let secondHalf = reports.suffix(reports.count - reports.count / 2).map(\.overall)
        let avg: ([Double]) -> Double = { $0.isEmpty ? 0 : $0.reduce(0, +) / Double($0.count) }
        return GlassCard {
            VStack(alignment: .leading, spacing: 6) {
                SectionHeader(title: "Measured output quality", subtitle: "Vision measurements of approved takes — never boosted by XP")
                LabeledValue(label: "Approved takes measured", value: "\(reports.count)")
                LabeledValue(label: "Average quality", value: reports.isEmpty ? "—" : "\(Int(avg(reports.map(\.overall)) * 100))%")
                if reports.count >= 4 {
                    let delta = avg(secondHalf) - avg(firstHalf)
                    LabeledValue(label: "Verified improvement", value: String(format: "%+.0f pts (later vs earlier takes)", delta * 100))
                } else {
                    LabeledValue(label: "Verified improvement", value: "Needs ≥ 4 measured takes")
                }
            }
        }
    }

    private var career: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Career timeline")
                let events = actor.careerEvents.sorted { $0.date > $1.date }
                if events.isEmpty { Text("No performances yet. Casting alone earns nothing — perform an approved rehearsal, audition or scene.").font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
                ForEach(events) { e in
                    HStack(alignment: .top, spacing: 10) {
                        Circle().fill(ZMF.gold).frame(width: 8, height: 8).padding(.top, 5)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.title).font(ZMF.label(13)).foregroundStyle(.white)
                            Text("+\(e.xp) XP · \(e.productionTitle) · \(e.date.formatted(date: .abbreviated, time: .omitted))").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                            if !e.detail.isEmpty { Text(e.detail).font(ZMF.label(11)).foregroundStyle(ZMF.gold) }
                            Text(e.skillDeltas.sorted { $0.value > $1.value }.map { "\(SkillDefinition.named($0.key)?.name ?? $0.key) +\($0.value)" }.joined(separator: ", "))
                                .font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                        }
                    }
                }
            }
        }
    }

    private var references: some View {
        VStack(spacing: 12) {
            GlassCard {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: "Reference library", subtitle: "Approved references condition every generation")
                    PhotosPicker(selection: $refItems, maxSelectionCount: 10, matching: .images) { Label("Add reference photos", systemImage: "plus") }
                        .foregroundStyle(ZMF.gold)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100))], spacing: 8) {
                        ForEach(actor.references) { r in
                            VStack(spacing: 4) {
                                StoredImage(file: r.fileName).frame(height: 120).clipShape(RoundedRectangle(cornerRadius: 10))
                                    .overlay(alignment: .topTrailing) { if r.approved { Image(systemName: "checkmark.seal.fill").foregroundStyle(ZMF.success).padding(4) } }
                                Text(r.kind).font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                                HStack {
                                    Button(r.approved ? "Unapprove" : "Approve") { r.approved.toggle() }.font(ZMF.label(10))
                                    Button("Headshot") { actor.headshotFile = r.fileName }.font(ZMF.label(10))
                                }
                                .foregroundStyle(ZMF.gold)
                            }
                            .contextMenu { Button("Delete", role: .destructive) { MediaStore.delete(r.fileName); context.delete(r) } }
                        }
                    }
                }
            }
            GlassCard {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: "Generate headshot candidates", subtitle: "Local Core ML diffusion · you approve")
                    Button(generating ? "Generating…" : "Generate candidate") { generate() }
                        .buttonStyle(GhostButtonStyle()).disabled(generating)
                    if let genMessage { Text(genMessage).font(ZMF.label(11)).foregroundStyle(ZMF.muted) }
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(candidates.indices, id: \.self) { i in
                                VStack {
                                    Image(uiImage: candidates[i]).resizable().scaledToFill().frame(width: 150, height: 150).clipped().cornerRadius(10)
                                    Button("Approve") { approve(candidates[i]); candidates.remove(at: i) }.font(ZMF.label(11)).foregroundStyle(ZMF.gold)
                                }
                            }
                        }
                    }
                }
            }
        }
        .onChange(of: refItems) { _, items in
            Task {
                for i in items {
                    guard let d = try? await i.loadTransferable(type: Data.self), let img = UIImage(data: d), let f = MediaStore.saveJPEG(img) else { continue }
                    let r = ActorReference(kind: .expression, fileName: f)
                    if let cg = img.cgImage { let q = QualityAnalyzer.analyze(image: cg, reference: nil); r.measuredSharpness = q.sharpness; r.faceDetected = q.faceDetected }
                    r.actor = actor
                    context.insert(r)
                }
                refItems = []
            }
        }
    }

    private func generate() {
        let decision = ConsentGuard.check(actor, for: .likeness)
        guard decision.allowed else { genMessage = decision.reason; return }
        generating = true
        Task {
            let ref = actor.mode == .original ? nil : MediaStore.image(actor.references.first(where: { $0.approved || $0.referenceKind == .drawing })?.fileName)
            let (img, msg) = await jarvis.generateImage(prompt: PromptBuilder.headshot(for: actor), reference: ref, strength: actor.mode == .drawing ? 0.75 : 0.45,
                                                        seed: UInt32(truncatingIfNeeded: actor.visualSeed + candidates.count), context: context)
            if let img { candidates.append(img) }
            genMessage = msg
            generating = false
        }
    }

    private func approve(_ img: UIImage) {
        guard let f = MediaStore.saveJPEG(img) else { return }
        let r = ActorReference(kind: .candidate, fileName: f)
        r.approved = true
        r.note = "Generated locally and approved by director"
        r.actor = actor
        context.insert(r)
        if actor.headshotFile == nil || actor.mode != .photo { actor.headshotFile = f }
        Haptics.success()
    }
}
