import SwiftUI
import SwiftData
import PhotosUI
import PencilKit

struct ActorEditorView: View {
    let actor: DigitalActor?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(JarvisDirector.self) private var jarvis
    @Query private var studios: [Studio]

    @State private var mode: ActorCreationMode = .original
    @State private var fullName = ""
    @State private var stageName = ""
    @State private var bio = ""
    @State private var ageLow = 20
    @State private var ageHigh = 28
    @State private var appearance = ""
    @State private var faceShape = ""
    @State private var hair = ""
    @State private var eyes = ""
    @State private var skin = ""
    @State private var build = ""
    @State private var height = 180
    @State private var facialHair = ""
    @State private var clothing = ""
    @State private var personality = ""
    @State private var speakingStyle = ""
    @State private var genres: Set<String> = []
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var photos: [UIImage] = []
    @State private var drawing = PKDrawing()
    @State private var isRealPerson = false
    @State private var consentSubject = ""
    @State private var consentLikeness = false
    @State private var consentVoice = false
    @State private var consentExport = false
    @State private var consentAttest = false

    var body: some View {
        Form {
            Section {
                Picker("Creation method", selection: $mode) {
                    ForEach(ActorCreationMode.allCases) { Label($0.rawValue, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(modeHelp).font(ZMF.label(11)).foregroundStyle(ZMF.muted)
            }
            Section("Identity") {
                TextField("Full name", text: $fullName)
                TextField("Stage name", text: $stageName)
                TextField("Biography", text: $bio, axis: .vertical)
                Stepper("Playing age from \(ageLow)", value: $ageLow, in: 5...90)
                Stepper("Playing age to \(ageHigh)", value: $ageHigh, in: ageLow...95)
            }
            Section("Appearance") {
                TextField("Overall appearance", text: $appearance, axis: .vertical)
                TextField("Face shape", text: $faceShape)
                TextField("Hair", text: $hair)
                TextField("Eye colour", text: $eyes)
                TextField("Skin appearance", text: $skin)
                TextField("Body proportions / build", text: $build)
                Stepper("Height \(height) cm", value: $height, in: 120...220)
                TextField("Facial hair", text: $facialHair)
                TextField("Clothing style", text: $clothing)
            }
            Section("Performance") {
                TextField("Personality", text: $personality, axis: .vertical)
                TextField("Speaking style", text: $speakingStyle)
                FlowChips(options: OnboardingView.allGenres, selection: $genres)
            }
            if mode == .photo {
                Section("Reference photographs") {
                    PhotosPicker(selection: $photoItems, maxSelectionCount: 12, matching: .images) { Label("Choose photos (front, profiles, ¾, full body, expressions)", systemImage: "photo.on.rectangle") }
                    if !photos.isEmpty {
                        ScrollView(.horizontal) { HStack { ForEach(photos.indices, id: \.self) { i in Image(uiImage: photos[i]).resizable().scaledToFill().frame(width: 70, height: 90).clipped().cornerRadius(8) } } }
                    }
                }
                Section("Consent (required for a real person)") {
                    Toggle("This is a real person", isOn: $isRealPerson)
                    if isRealPerson {
                        TextField("Person's name", text: $consentSubject)
                        Toggle("Likeness may be used for generation", isOn: $consentLikeness)
                        Toggle("Voice may be used for synthesis", isOn: $consentVoice)
                        Toggle("Productions featuring them may be exported", isOn: $consentExport)
                        Toggle("I am this person, or they have explicitly granted me these permissions", isOn: $consentAttest)
                        Text("Permissions are stored with the actor and enforced at casting, generation, voice synthesis and export. They can be revoked at any time.").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                    }
                }
            }
            if mode == .drawing {
                Section("Draw your actor") {
                    DrawingCanvas(drawing: $drawing).frame(height: 320).clipShape(RoundedRectangle(cornerRadius: 12))
                    PhotosPicker(selection: $photoItems, maxSelectionCount: 4, matching: .images) { Label("Or import concept art", systemImage: "photo") }
                    Text("With an image model installed, the drawing is used as the starting image (image-to-image) to create live-action candidates for your approval.").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                }
            }
            Section {
                Button(actor == nil ? "Sign to ZMF Talent Agency" : "Save") { save() }
                    .disabled(!canSave)
            }
        }
        .scrollContentBackground(.hidden)
        .background(CinematicBackground())
        .navigationTitle(actor == nil ? "New Digital Actor" : "Edit Actor")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        .onChange(of: photoItems) { _, items in
            Task {
                var loaded: [UIImage] = []
                for i in items { if let d = try? await i.loadTransferable(type: Data.self), let img = UIImage(data: d) { loaded.append(img) } }
                photos = loaded
            }
        }
        .onAppear(perform: load)
    }

    private var modeHelp: String {
        switch mode {
        case .original: "Describe a fictional actor. With an image model installed, J.A.R.V.I.S. generates headshot candidates for you to approve."
        case .photo: "Use your own photos or photos of people who explicitly consented. ZMF builds a reference library for identity conditioning; it does not claim exact biological replication."
        case .drawing: "Sketch or import concept art; it becomes the starting point for live-action candidates."
        }
    }

    private var canSave: Bool {
        guard !fullName.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        if mode == .photo && isRealPerson { return consentAttest && !consentSubject.isEmpty }
        return true
    }

    private func load() {
        guard let a = actor else { return }
        mode = a.mode; fullName = a.fullName; stageName = a.stageName; bio = a.biography
        ageLow = a.playingAgeLow; ageHigh = a.playingAgeHigh; appearance = a.appearance; faceShape = a.faceShape
        hair = a.hair; eyes = a.eyeColor; skin = a.skin; build = a.build; height = a.heightCm; facialHair = a.facialHair
        clothing = a.wardrobeStyle; personality = a.personality; speakingStyle = a.speakingStyle; genres = Set(a.specialtyGenres)
        isRealPerson = a.isRealPersonLikeness
    }

    private func save() {
        let a = actor ?? DigitalActor(fullName: fullName, stageName: stageName, mode: mode)
        a.fullName = fullName; a.stageName = stageName.isEmpty ? fullName : stageName; a.biography = bio
        a.playingAgeLow = ageLow; a.playingAgeHigh = max(ageLow, ageHigh); a.appearance = appearance; a.faceShape = faceShape
        a.hair = hair; a.eyeColor = eyes; a.skin = skin; a.build = build; a.heightCm = height; a.facialHair = facialHair
        a.wardrobeStyle = clothing; a.personality = personality; a.speakingStyle = speakingStyle; a.specialtyGenres = Array(genres).sorted()
        a.creationMode = mode.rawValue
        a.isRealPersonLikeness = mode == .photo && isRealPerson
        if actor == nil { context.insert(a) }

        if a.consent == nil {
            let c = ConsentRecord(subjectName: isRealPerson ? consentSubject : a.fullName, grantedBy: isRealPerson ? (studios.first?.founderName ?? "User") : "Fictional", isFictional: !isRealPerson)
            if isRealPerson {
                c.likenessAllowed = consentLikeness
                c.voiceSynthesisAllowed = consentVoice
                c.exportAllowed = consentExport
                c.notes = "User attested consent on \(Date().formatted())"
            }
            c.actor = a
            context.insert(c)
        }

        var kinds: [ReferenceKind] = [.front, .leftProfile, .rightProfile, .threeQuarter, .fullBody, .expression]
        for img in photos {
            guard let f = MediaStore.saveJPEG(img) else { continue }
            let kind: ReferenceKind = mode == .drawing ? .drawing : (kinds.isEmpty ? .expression : kinds.removeFirst())
            let r = ActorReference(kind: kind, fileName: f)
            if let cg = img.cgImage {
                let q = QualityAnalyzer.analyze(image: cg, reference: nil)
                r.measuredSharpness = q.sharpness
                r.faceDetected = q.faceDetected
                r.approved = mode == .photo && q.faceDetected
            }
            r.actor = a
            context.insert(r)
            if a.headshotFile == nil, kind == .front || kind == .drawing { a.headshotFile = f }
        }
        if mode == .drawing && !drawing.bounds.isEmpty {
            let img = drawing.image(from: drawing.bounds.insetBy(dx: -20, dy: -20), scale: 2)
            if let f = MediaStore.saveJPEG(img) {
                let r = ActorReference(kind: .drawing, fileName: f)
                r.actor = a
                context.insert(r)
                if a.headshotFile == nil { a.headshotFile = f }
            }
        }
        try? context.save()
        studios.first?.xp += actor == nil ? 15 : 0
        jarvis.say("\(a.displayName) signed to the agency (\(a.actorCode)).")
        Haptics.success()
        dismiss()
    }
}
