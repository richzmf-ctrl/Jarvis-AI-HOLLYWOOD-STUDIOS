import SwiftUI
import SceneKit
import RealityKit
import UniformTypeIdentifiers
import JarvisCore
import JarvisApple

/// The owner's digital double: a 3D scan of themselves (made here with Object Capture, or imported as USDZ from a
/// scanning app) that J.A.R.V.I.S. auto-rigs and casts in 3D Worlds. Everything stays on this iPhone.
struct DigitalDoubleProfile: Codable, Equatable {
    var name = "Me"
    var heightCm = 178.0
    var consent = false
    var castInWorlds = true
    var source = ""
    var createdAt = Date()

    static let folder = "DigitalDouble"
    static let scanRelativePath = "DigitalDouble/double.usdz"
    static var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    static var scanURL: URL { docs.appendingPathComponent(scanRelativePath) }
    static var profileURL: URL { docs.appendingPathComponent(folder).appendingPathComponent("profile.json") }

    static func load() -> DigitalDoubleProfile? {
        guard FileManager.default.fileExists(atPath: scanURL.path), let d = try? Data(contentsOf: profileURL) else { return nil }
        return try? JSONDecoder().decode(DigitalDoubleProfile.self, from: d)
    }
    func save() throws {
        try FileManager.default.createDirectory(at: Self.docs.appendingPathComponent(Self.folder), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: Self.profileURL, options: .atomic)
    }
    /// Casts the double as the lead of a planned world, if the owner consented and enabled it.
    static func cast(into r: inout WorldRecipe) {
        guard let p = load(), p.consent, p.castInWorlds, !r.characters.isEmpty else { return }
        r.characters[0].scanFile = scanRelativePath
        r.characters[0].heightM = p.heightCm / 100
        r.characters[0].name = p.name
        r.notes.append("\(p.name) is played by your digital double (3D scan, auto-rigged on device).")
    }
}

/// Guided Object Capture on LiDAR iPhones, then on-device photogrammetry to a USDZ.
@MainActor final class DoubleCapture: ObservableObject {
    @Published var session: ObjectCaptureSession?
    @Published var state = ""
    @Published var progress: Double?
    @Published var finished = false
    var root: URL { DigitalDoubleProfile.docs.appendingPathComponent("DigitalDouble/Capture") }

    func start() {
        let fm = FileManager.default
        try? fm.removeItem(at: root)
        let images = root.appendingPathComponent("Images"), checkpoint = root.appendingPathComponent("Checkpoint")
        try? fm.createDirectory(at: images, withIntermediateDirectories: true)
        try? fm.createDirectory(at: checkpoint, withIntermediateDirectories: true)
        var cfg = ObjectCaptureSession.Configuration()
        cfg.checkpointDirectory = checkpoint
        let s = ObjectCaptureSession()
        s.start(imagesDirectory: images, configuration: cfg)
        session = s; finished = false
        Task { [weak self] in
            for await st in s.stateUpdates {
                guard let self else { return }
                switch st {
                case .ready: self.state = "Ready — point at the person, then tap Detect."
                case .detecting: self.state = "Adjust the box around the whole body, then tap Start capture."
                case .capturing: self.state = "Walk slowly all the way around. The subject must stay perfectly still."
                case .finishing: self.state = "Finishing capture…"
                case .completed: self.state = "Capture complete."; self.finished = true
                case .failed(let e): self.state = "Capture failed: \(e.localizedDescription)"
                default: self.state = "Starting camera…"
                }
            }
        }
    }

    func reconstruct(to out: URL) async throws {
        progress = 0
        var cfg = PhotogrammetrySession.Configuration()
        cfg.checkpointDirectory = root.appendingPathComponent("Checkpoint")
        let ps = try PhotogrammetrySession(input: root.appendingPathComponent("Images"), configuration: cfg)
        try ps.process(requests: [.modelFile(url: out)])
        for try await o in ps.outputs {
            switch o {
            case .requestProgress(_, let f): progress = f
            case .requestError(_, let e): progress = nil; throw e
            case .processingComplete: progress = nil; return
            default: break
            }
        }
    }
}

struct DigitalDoubleView: View {
    @State private var profile = DigitalDoubleProfile.load() ?? DigitalDoubleProfile()
    @State private var hasScan = DigitalDoubleProfile.load() != nil
    @State private var importing = false
    @State private var capturing = false
    @StateObject private var capture = DoubleCapture()
    @State private var status = ""
    @State private var report: ScannedActor.Report?
    @State private var preview: WorldScene?
    @State private var playback: WorldPlayback?
    @State private var building = false

    var body: some View {
        ScreenScaffold(title: "My Digital Double") {
            Card(title: "1 · Consent") {
                Toggle("This scan is of me (or I have the person's written consent)", isOn: $profile.consent)
                TextField("Name in credits", text: $profile.name)
                Stepper(String(format: "Height %.0f cm", profile.heightCm), value: $profile.heightCm, in: 120...220, step: 1)
                Text("Your double never leaves this iPhone. J.A.R.V.I.S. will not create doubles of other real people without their consent.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Card(title: "2 · Scan") {
                if ObjectCaptureSession.isSupported {
                    Button(capturing ? "Capturing…" : "Scan with Object Capture (LiDAR)") { capturing = true; capture.start() }
                        .jarvisButton().disabled(!profile.consent || capturing)
                } else {
                    Text("Object Capture isn't supported on this device; import a USDZ scan instead.").font(.caption)
                }
                Button("Import USDZ scan (Polycam, Scaniverse, Reality Composer…)") { importing = true }.jarvisButton(false).disabled(!profile.consent)
                Text("Honest limits: Apple's Object Capture is designed for still objects. A second person must walk around you while you hold a relaxed A-pose (arms slightly out) without moving; any motion blurs the scan. Hair, glasses and shiny clothes reconstruct poorly. Dedicated body-scan apps usually do better — import their USDZ here.")
                    .font(.caption2).foregroundStyle(.secondary)
                if let p = capture.progress { ProgressView("Reconstructing 3D model on device", value: p) }
            }
            if hasScan {
                Card(title: "3 · Your double") {
                    if let preview, let playback {
                        SceneView(scene: preview.scene, pointOfView: preview.cameraNode, options: [.allowsCameraControl], delegate: playback)
                            .frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    Button(building ? "Rigging…" : "Auto-rig and preview") { buildPreview() }.jarvisButton().disabled(building || !profile.consent)
                    if let r = report {
                        Text("\(r.vertices) vertices · \(r.triangles) triangles · \(r.materials) materials").font(.caption)
                        Text(r.skeletonSource == "vision-2d-keypoints" ? "Skeleton fitted from \(r.detectedJoints) body joints detected on your scan." :
                             "Body joints weren't detected on the scan; skeleton placed from standard proportions (check the preview).").font(.caption2)
                    }
                    Toggle("Cast my double as the lead in Worlds", isOn: $profile.castInWorlds)
                    Button("Delete my double", role: .destructive) { deleteDouble() }.font(.caption)
                    Text("Your double performs J.A.R.V.I.S. choreography or your own captured motion (Worlds › Act it out). It is a textured 3D scan with automatic skinning — realistic proportions and colours, but no facial animation or cloth simulation.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            if !status.isEmpty { Text(status).font(.caption) }
        }
        .onChange(of: profile) { _, p in if hasScan { try? p.save() } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.usdz]) { result in
            switch result {
            case .success(let url): importScan(url)
            case .failure(let e): status = "Import failed: \(e.localizedDescription)"
            }
        }
        .fullScreenCover(isPresented: $capturing) { captureCover }
    }

    @ViewBuilder private var captureCover: some View {
        ZStack(alignment: .bottom) {
            if let s = capture.session { ObjectCaptureView(session: s).ignoresSafeArea() } else { Color.black.ignoresSafeArea() }
            VStack(spacing: 10) {
                Text(capture.state).font(.callout).padding(8).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                HStack {
                    Button("Cancel") { capture.session?.cancel(); capturing = false }.jarvisButton(false)
                    Button("Detect") { _ = capture.session?.startDetecting() }.jarvisButton(false)
                    Button("Start capture") { capture.session?.startCapturing() }.jarvisButton()
                    Button("Finish") { capture.session?.finish() }.jarvisButton()
                }
            }.padding(.bottom, 30)
        }
        .onChange(of: capture.finished) { _, done in
            guard done else { return }
            capturing = false
            Task {
                do {
                    try FileManager.default.createDirectory(at: DigitalDoubleProfile.docs.appendingPathComponent(DigitalDoubleProfile.folder), withIntermediateDirectories: true)
                    let tmp = DigitalDoubleProfile.docs.appendingPathComponent("DigitalDouble/scan-new.usdz")
                    try? FileManager.default.removeItem(at: tmp)
                    try await capture.reconstruct(to: tmp)
                    try install(tmp, source: "Object Capture on this iPhone")
                } catch { status = "Reconstruction failed: \(error.localizedDescription)" }
            }
        }
    }

    private func importScan(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        do {
            try FileManager.default.createDirectory(at: DigitalDoubleProfile.docs.appendingPathComponent(DigitalDoubleProfile.folder), withIntermediateDirectories: true)
            let tmp = DigitalDoubleProfile.docs.appendingPathComponent("DigitalDouble/scan-new.usdz")
            try? FileManager.default.removeItem(at: tmp)
            try FileManager.default.copyItem(at: url, to: tmp)
            try install(tmp, source: "Imported \(url.lastPathComponent)")
        } catch { status = "Import failed: \(error.localizedDescription)" }
    }

    private func install(_ tmp: URL, source: String) throws {
        let dst = DigitalDoubleProfile.scanURL
        try? FileManager.default.removeItem(at: dst)
        try FileManager.default.moveItem(at: tmp, to: dst)
        profile.source = source; profile.createdAt = Date()
        try profile.save()
        hasScan = true; status = "Scan saved (\(source)). Tap Auto-rig and preview."
        report = nil; preview = nil; playback = nil
    }

    private func buildPreview() {
        building = true; status = ""
        let p = profile
        Task.detached(priority: .userInitiated) {
            var r = WorldDirector.plan(prompt: "A lone hero walks through a quiet park at sunset")
            r.sanitise()
            r.characters[0].scanFile = DigitalDoubleProfile.scanRelativePath
            r.characters[0].heightM = p.heightCm / 100
            r.characters[0].name = p.name
            let w = WorldScene(recipe: r)
            await MainActor.run {
                building = false
                if let e = w.scanErrors[0] { status = "Could not rig the scan: \(e)"; return }
                report = w.scanReports[0]; preview = w; playback = WorldPlayback(world: w)
            }
        }
    }

    private func deleteDouble() {
        try? FileManager.default.removeItem(at: DigitalDoubleProfile.docs.appendingPathComponent(DigitalDoubleProfile.folder))
        hasScan = false; report = nil; preview = nil; playback = nil; profile = DigitalDoubleProfile()
        status = "Your digital double was deleted from this iPhone."
    }
}
