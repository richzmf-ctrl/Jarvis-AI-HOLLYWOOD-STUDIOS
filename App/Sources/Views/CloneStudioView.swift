import SwiftUI
import PhotosUI
import SceneKit
import RealityKit
import ImageIO
import UniformTypeIdentifiers
import JarvisCore
import JarvisApple

/// Shared on-device clone library (Documents/Clones). Migrates a V0.2 "My Double" scan on first use.
enum CloneStore {
    static var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    static let shared: CloneLibrary = {
        let lib = CloneLibrary(root: docs.appendingPathComponent("Clones"))
        let legacy = docs.appendingPathComponent("DigitalDouble/double.usdz"), profile = docs.appendingPathComponent("DigitalDouble/profile.json")
        if FileManager.default.fileExists(atPath: legacy.path), let d = try? Data(contentsOf: profile),
           let p = try? JSONSerialization.jsonObject(with: d) as? [String: Any], p["consent"] as? Bool == true {
            if (try? lib.add(name: p["name"] as? String ?? "Me", heightM: (p["heightCm"] as? Double ?? 178) / 100, consent: .isMe, consentNote: "",
                             method: .imported, modelAt: legacy, notes: ["Migrated from V0.2 My Double"])) != nil {
                try? FileManager.default.removeItem(at: docs.appendingPathComponent("DigitalDouble"))
            }
        }
        return lib
    }()
    static func scratch() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("clone-build-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
}

/// Loads a picked photo upright (EXIF orientation applied), long side ≤ 2048 px.
struct PickedPhoto: Transferable {
    let image: CGImage
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { data in
            guard let src = CGImageSourceCreateWithData(data as CFData, nil),
                  let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                         kCGImageSourceCreateThumbnailWithTransform: true,
                                                                         kCGImageSourceThumbnailMaxPixelSize: 2048] as CFDictionary)
            else { throw CocoaError(.fileReadCorruptFile) }
            return PickedPhoto(image: img)
        }
    }
}

/// Guided Object Capture on LiDAR iPhones (images for photogrammetry).
@MainActor final class DoubleCapture: ObservableObject {
    @Published var session: ObjectCaptureSession?
    @Published var state = ""
    @Published var finished = false
    let root = CloneStore.scratch()
    var images: URL { root.appendingPathComponent("Images") }

    func start() {
        try? FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        let checkpoint = root.appendingPathComponent("Checkpoint")
        try? FileManager.default.createDirectory(at: checkpoint, withIntermediateDirectories: true)
        var cfg = ObjectCaptureSession.Configuration(); cfg.checkpointDirectory = checkpoint
        let s = ObjectCaptureSession()
        s.start(imagesDirectory: images, configuration: cfg)
        session = s; finished = false
        Task { [weak self] in
            for await st in s.stateUpdates {
                guard let self else { return }
                switch st {
                case .ready: self.state = "Ready — point at the person, then tap Detect."
                case .detecting: self.state = "Fit the box around the whole body, then tap Start capture."
                case .capturing: self.state = "Walk slowly all the way around. The person must stay perfectly still."
                case .finishing: self.state = "Finishing capture…"
                case .completed: self.state = "Capture complete."; self.finished = true
                case .failed(let e): self.state = "Capture failed: \(e.localizedDescription)"
                default: self.state = "Starting camera…"
                }
            }
        }
    }
}

struct CloneStudioView: View {
    @State private var clones = CloneStore.shared.all()
    // identity & consent
    @State private var name = "Me"
    @State private var heightCm = 178.0
    @State private var consentKind = 0            // 0 none, 1 me, 2 written consent
    @State private var consentNote = ""
    // photo clone
    @State private var frontItem: PhotosPickerItem?
    @State private var backItem: PhotosPickerItem?
    @State private var sideItem: PhotosPickerItem?
    @State private var front: CGImage?
    @State private var back: CGImage?
    @State private var side: CGImage?
    // video & scan
    @State private var turnItem: PhotosPickerItem?
    @State private var scanItems: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var capturing = false
    @StateObject private var capture = DoubleCapture()
    @State private var busy = false
    @State private var progress: Double?
    @State private var status = ""
    // preview
    @State private var previewWorld: WorldScene?
    @State private var playback: WorldPlayback?
    @State private var previewReport = ""

    private var consent: ActorClone.Consent? { consentKind == 1 ? .isMe : consentKind == 2 ? .writtenConsent : nil }
    private var consentOK: Bool { consent == .isMe || (consent == .writtenConsent && consentNote.trimmingCharacters(in: .whitespaces).count >= 3) }

    var body: some View {
        ScreenScaffold(title: "Digital Actor Clone") {
            identityCard
            photoCard
            videoCard
            scanCard
            statusRow
            castCard
        }
        .onChange(of: frontItem) { _, i in load(i) { front = $0 } }
        .onChange(of: backItem) { _, i in load(i) { back = $0 } }
        .onChange(of: sideItem) { _, i in load(i) { side = $0 } }
        .onChange(of: turnItem) { _, i in if let i { buildFromVideo(i) } }
        .onChange(of: scanItems) { _, items in if !items.isEmpty { photogrammetry(items) } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.usdz]) { r in if case .success(let u) = r { importScan(u) } }
        .fullScreenCover(isPresented: $capturing) { captureCover }
    }

    @ViewBuilder private var identityCard: some View {
        Card(title: "1 · Who is being cloned?") {
            TextField("Actor name (credits)", text: $name)
            Stepper(String(format: "Height %.0f cm", heightCm), value: $heightCm, in: 100...230, step: 1)
            Picker("Consent", selection: $consentKind) {
                Text("Choose…").tag(0); Text("This is me").tag(1); Text("Written consent").tag(2)
            }.pickerStyle(.segmented)
            if consentKind == 2 { TextField("Who consented, how and when (e.g. signed release, date)", text: $consentNote) }
            Text("Clones are only made of you or of people who gave written consent. Clones of celebrities or anyone else without consent are not allowed. Everything stays on this iPhone.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var photoCard: some View {
        Card(title: "2a · Photo Clone (any iPhone)") {
            Text("One head-to-toe front photo is enough; add back and side photos for a more accurate clone. Stand straight, arms slightly away from the body, plain background if possible.")
                .font(.caption2)
            HStack(spacing: 8) {
                photoSlot("Front *", $frontItem, front)
                photoSlot("Back", $backItem, back)
                photoSlot("Side", $sideItem, side)
            }
            Button(busy ? "Working…" : "Build Photo Clone") { buildFromPhotos() }.jarvisButton().disabled(front == nil || !consentOK || busy)
        }
    }

    @ViewBuilder private var videoCard: some View {
        Card(title: "2b · Turn-around Video Clone") {
            Text("Film the person turning slowly 360° in place (or walk around them), whole body in frame. J.A.R.V.I.S. picks the best front, back and side frames.")
                .font(.caption2)
            PhotosPicker("Choose turn-around video", selection: $turnItem, matching: .videos).disabled(!consentOK || busy)
        }
    }

    @ViewBuilder private var scanCard: some View {
        Card(title: "2c · True 3D Scan (photogrammetry)") {
            Text("For the most realistic clone: 20–200 overlapping photos taken all around the person (who stays perfectly still), or a slow walk-around video. Reconstructed on device with Apple Photogrammetry.")
                .font(.caption2)
            if PhotoCloneBuilder.photogrammetrySupported {
                PhotosPicker("Choose 20+ photos and/or a walk-around video", selection: $scanItems, maxSelectionCount: 200, matching: .any(of: [.images, .videos]))
                    .disabled(!consentOK || busy)
                if ObjectCaptureSession.isSupported {
                    Button("Guided LiDAR capture (Object Capture)") { capturing = true; capture.start() }.jarvisButton(false).disabled(!consentOK || busy)
                }
            } else {
                Text("Photogrammetry isn't supported on this device — use the Photo or Video Clone.").font(.caption).foregroundStyle(.orange)
            }
            Button("Import USDZ scan (Polycam, Scaniverse…)") { importing = true }.jarvisButton(false).disabled(!consentOK || busy)
        }
    }

    @ViewBuilder private var statusRow: some View {
        if let p = progress { ProgressView(status, value: p) } else if !status.isEmpty { Text(status).font(.caption) }
    }

    @ViewBuilder private var castCard: some View {
        Card(title: "3 · Your clone cast") {
            if clones.isEmpty { Text("No clones yet.").font(.caption) }
            ForEach(clones) { c in
                HStack {
                    VStack(alignment: .leading) {
                        Text(c.name).font(.headline)
                        Text("\(c.method.rawValue) · \(Int(c.heightM * 100)) cm · \(c.consent == .isMe ? "self" : "consent: \(c.consentNote)")").font(.caption2)
                    }
                    Spacer()
                    Button("Preview") { preview(c) }.font(.caption)
                    Button(role: .destructive) { try? CloneStore.shared.remove(c.id); clones = CloneStore.shared.all() } label: { Image(systemName: "trash") }
                }
            }
            if let previewWorld, let playback {
                SceneView(scene: previewWorld.scene, pointOfView: previewWorld.cameraNode, options: [.allowsCameraControl], delegate: playback)
                    .frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 12))
                Text(previewReport).font(.caption2)
            }
            Text("Cast clones in Worlds › Cast. Clones are textured, auto-rigged 3D bodies: realistic proportions, colours and photo texture; no facial animation or cloth simulation. Photo/Video Clones approximate depth from silhouettes; photogrammetry scans capture true shape.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func photoSlot(_ label: String, _ item: Binding<PhotosPickerItem?>, _ img: CGImage?) -> some View {
        PhotosPicker(selection: item, matching: .images) {
            VStack {
                if let img { Image(decorative: img, scale: 1).resizable().scaledToFill().frame(width: 90, height: 130).clipped() }
                else { RoundedRectangle(cornerRadius: 8).stroke(.secondary).frame(width: 90, height: 130).overlay(Image(systemName: "person.crop.rectangle")) }
                Text(label).font(.caption2)
            }
        }.disabled(!consentOK)
    }

    private func load(_ item: PhotosPickerItem?, _ set: @escaping (CGImage?) -> Void) {
        guard let item else { set(nil); return }
        Task { set((try? await item.loadTransferable(type: PickedPhoto.self))?.image) }
    }

    private func save(_ model: URL, method: ActorClone.Method, notes: [String]) {
        do {
            let c = try CloneStore.shared.add(name: name, heightM: heightCm / 100, consent: consent, consentNote: consentNote, method: method, modelAt: model, notes: notes)
            clones = CloneStore.shared.all()
            status = "\(c.name) saved (\(method.rawValue)). " + notes.first.map { "Note: \($0)" }.orEmpty
            preview(c)
        } catch { status = error.localizedDescription }
    }

    private func buildFromPhotos() {
        guard let front else { return }
        busy = true; status = "Building Photo Clone on device…"
        let photos = PhotoCloneBuilder.Photos(front: front, back: back, side: side), h = heightCm / 100
        Task.detached(priority: .userInitiated) {
            let r = Result<PhotoCloneBuilder.Result, Error>(catching: {
                let dir = CloneStore.scratch()
                // Keep the source photos with the clone: Clone Cinema performs from them.
                try PhotoCloneBuilder.writeFrames([photos.front], to: dir, prefix: "front")
                if let b = photos.back { try PhotoCloneBuilder.writeFrames([b], to: dir, prefix: "back") }
                return try PhotoCloneBuilder.build(photos, heightM: h, outDir: dir)
            })
            await MainActor.run {
                busy = false
                switch r {
                case .success(let res): save(res.modelURL, method: .photos, notes: res.notes)
                case .failure(let e): status = "Photo Clone failed: \(e.localizedDescription)"
                }
            }
        }
    }

    private func buildFromVideo(_ item: PhotosPickerItem) {
        busy = true; status = "Reading the turn-around video…"
        let h = heightCm / 100
        Task {
            do {
                guard let movie = try await item.loadTransferable(type: MovieFile.self) else { throw PhotoCloneBuilder.CloneError.videoUnreadable }
                let v = try await PhotoCloneBuilder.views(fromVideo: movie.url)
                status = "Picked front/back/side frames — building clone…"
                let res = try await Task.detached { () throws -> PhotoCloneBuilder.Result in
                    let dir = CloneStore.scratch()
                    try PhotoCloneBuilder.writeFrames([v.photos.front], to: dir, prefix: "front")
                    return try PhotoCloneBuilder.build(v.photos, heightM: h, outDir: dir)
                }.value
                busy = false; turnItem = nil
                save(res.modelURL, method: .video, notes: res.notes)
            } catch { busy = false; turnItem = nil; status = "Video Clone failed: \(error.localizedDescription)" }
        }
    }

    private func photogrammetry(_ items: [PhotosPickerItem]) {
        busy = true; status = "Preparing photos for photogrammetry…"
        Task {
            let dir = CloneStore.scratch(), images = dir.appendingPathComponent("Images")
            do {
                try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
                var count = 0
                for (i, item) in items.enumerated() {
                    if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                        guard let movie = try await item.loadTransferable(type: MovieFile.self) else { continue }
                        let frames = try await PhotoCloneBuilder.frames(fromVideo: movie.url, count: 80)
                        try PhotoCloneBuilder.writeFrames(frames, to: images, prefix: "v\(i)"); count += frames.count
                    } else if let data = try await item.loadTransferable(type: Data.self) {
                        let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                        try data.write(to: images.appendingPathComponent(String(format: "p%04d.%@", i, ext))); count += 1
                    }
                }
                guard count >= 20 else { throw NSError(domain: "Clone", code: 1, userInfo: [NSLocalizedDescriptionKey: "Photogrammetry needs at least 20 images (got \(count))."]) }
                status = "Reconstructing 3D scan from \(count) images (this can take several minutes)…"; progress = 0
                let out = dir.appendingPathComponent("scan.usdz")
                try await PhotoCloneBuilder.photogrammetry(images: images, output: out) { f in Task { @MainActor in progress = f } }
                progress = nil; busy = false; scanItems = []
                save(out, method: .photogrammetry, notes: ["True multi-view scan from \(count) images."])
            } catch { progress = nil; busy = false; scanItems = []; status = "Scan failed: \(error.localizedDescription)" }
        }
    }

    private func importScan(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource(); defer { if ok { url.stopAccessingSecurityScopedResource() } }
        let dst = CloneStore.scratch().appendingPathComponent(url.lastPathComponent)
        do { try FileManager.default.copyItem(at: url, to: dst); save(dst, method: .imported, notes: ["Imported \(url.lastPathComponent)"]) }
        catch { status = "Import failed: \(error.localizedDescription)" }
    }

    private func preview(_ c: ActorClone) {
        previewReport = "Auto-rigging \(c.name)…"
        let model = CloneStore.shared.modelURL(c).path, h = c.heightM, n = c.name
        Task.detached(priority: .userInitiated) {
            var r = WorldDirector.plan(prompt: "A lone hero walks through a quiet park at sunset")
            r.sanitise(); r.characters[0].scanFile = model; r.characters[0].heightM = h; r.characters[0].name = n
            let w = WorldScene(recipe: r)
            await MainActor.run {
                if let e = w.scanErrors[0] { previewReport = "Could not rig \(n): \(e)"; return }
                previewWorld = w; playback = WorldPlayback(world: w)
                if let rep = w.scanReports[0] {
                    previewReport = "\(rep.vertices) vertices · skeleton " + (rep.skeletonSource == "vision-2d-keypoints" ? "fitted from \(rep.detectedJoints) detected body joints" : "from proportions")
                }
            }
        }
    }

    @ViewBuilder private var captureCover: some View {
        ZStack(alignment: .bottom) {
            if let s = capture.session { ObjectCaptureView(session: s).ignoresSafeArea() } else { Color.black.ignoresSafeArea() }
            VStack(spacing: 10) {
                Text(capture.state).font(.callout).padding(8).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                HStack {
                    Button("Cancel") { capture.session?.cancel(); capturing = false }.jarvisButton(false)
                    Button("Detect") { _ = capture.session?.startDetecting() }.jarvisButton(false)
                    Button("Start") { capture.session?.startCapturing() }.jarvisButton()
                    Button("Finish") { capture.session?.finish() }.jarvisButton()
                }
            }.padding(.bottom, 30)
        }
        .onChange(of: capture.finished) { _, done in
            guard done else { return }
            capturing = false; busy = true; status = "Reconstructing your Object Capture scan…"; progress = 0
            Task {
                do {
                    let out = CloneStore.scratch().appendingPathComponent("scan.usdz")
                    try await PhotoCloneBuilder.photogrammetry(images: capture.images, output: out) { f in Task { @MainActor in progress = f } }
                    progress = nil; busy = false
                    save(out, method: .objectCapture, notes: ["Guided LiDAR Object Capture scan."])
                } catch { progress = nil; busy = false; status = "Reconstruction failed: \(error.localizedDescription)" }
            }
        }
    }
}

private extension Optional where Wrapped == String { var orEmpty: String { self ?? "" } }
