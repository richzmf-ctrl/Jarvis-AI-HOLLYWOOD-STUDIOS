import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import AVKit
import PencilKit

struct MovieFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { received in
            let dest = MediaStore.newURL(in: MediaStore.video, ext: received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: dest)
            return MovieFile(url: dest)
        }
    }
}

struct StoredImage: View {
    let file: String?
    var placeholder: String = "person.crop.rectangle"
    var contentMode: ContentMode = .fill
    var body: some View {
        if let img = MediaStore.image(file) {
            Image(uiImage: img).resizable().aspectRatio(contentMode: contentMode)
        } else {
            ZStack {
                LinearGradient(colors: [ZMF.panel, ZMF.charcoal], startPoint: .top, endPoint: .bottom)
                Image(systemName: placeholder).font(.system(size: 28, weight: .light)).foregroundStyle(ZMF.gold.opacity(0.5))
            }
        }
    }
}

struct VideoThumbnail: View {
    let file: String?
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            if let image { Image(uiImage: image).resizable().scaledToFill() } else { ZMF.panel }
            Image(systemName: "play.circle.fill").font(.title).foregroundStyle(.white.opacity(0.85))
        }
        .task(id: file) {
            guard let url = MediaStore.url(file) else { return }
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 480, height: 480)
            if let cg = try? await gen.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image { image = UIImage(cgImage: cg) }
        }
    }
}

/// UIKit camera for stills and live-action footage capture.
struct CameraCapture: UIViewControllerRepresentable {
    enum Mode { case photo, video }
    let mode: Mode
    var onPhoto: (UIImage) -> Void = { _ in }
    var onVideo: (URL) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        p.mediaTypes = mode == .photo ? [UTType.image.identifier] : [UTType.movie.identifier]
        if mode == .video && p.sourceType == .camera {
            p.videoQuality = .typeHigh
            p.cameraCaptureMode = .video
        }
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraCapture
        init(_ p: CameraCapture) { parent = p }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { parent.onPhoto(img) }
            if let url = info[.mediaURL] as? URL {
                let dest = MediaStore.newURL(in: MediaStore.video, ext: url.pathExtension.isEmpty ? "mov" : url.pathExtension)
                try? FileManager.default.copyItem(at: url, to: dest)
                parent.onVideo(dest)
            }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}

struct DrawingCanvas: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    func makeUIView(context: Context) -> PKCanvasView {
        let v = PKCanvasView()
        v.drawingPolicy = .anyInput
        v.backgroundColor = .white
        v.tool = PKInkingTool(.pen, color: .black, width: 4)
        v.delegate = context.coordinator
        return v
    }
    func updateUIView(_ v: PKCanvasView, context: Context) { if v.drawing != drawing { v.drawing = drawing } }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, PKCanvasViewDelegate {
        let parent: DrawingCanvas
        init(_ p: DrawingCanvas) { parent = p }
        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) { parent.drawing = canvasView.drawing }
    }
}

struct FullScreenPlayer: View {
    let url: URL
    var startAt: Double = 0
    var onClose: (Double) -> Void = { _ in }
    @State private var player = AVPlayer()
    var body: some View {
        VideoPlayer(player: player)
            .ignoresSafeArea()
            .background(Color.black)
            .onAppear {
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
                player.replaceCurrentItem(with: AVPlayerItem(url: url))
                if startAt > 0 { player.seek(to: CMTime(seconds: startAt, preferredTimescale: 600)) }
                player.play()
            }
            .onDisappear {
                onClose(player.currentTime().seconds)
                player.pause()
            }
    }
}

struct LabeledValue: View {
    let label: String
    let value: String
    var body: some View {
        HStack {
            Text(label).font(ZMF.label(13)).foregroundStyle(ZMF.muted)
            Spacer()
            Text(value).font(ZMF.label(13)).foregroundStyle(.white).multilineTextAlignment(.trailing)
        }
    }
}

struct CapabilityBadge: View {
    let status: CapabilityStatus
    var body: some View {
        StatusPill(text: status.rawValue, color: {
            switch status {
            case .verified: return ZMF.success
            case .available: return ZMF.gold
            case .needsModel: return ZMF.warning
            case .unavailable, .notSupported: return ZMF.danger
            }
        }())
    }
}

struct JobBanner: View {
    @Environment(JarvisDirector.self) private var jarvis
    var body: some View {
        if let title = jarvis.activeJobTitle {
            GlassCard(padding: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: "cpu").foregroundStyle(ZMF.gold)
                        Text(title).font(ZMF.label(13)).foregroundStyle(.white)
                        Spacer()
                        Button("Pause") { if ProductionAutopilot.shared.isRunning { ProductionAutopilot.shared.cancel() } else { jarvis.cancel() } }.font(ZMF.caps(11)).foregroundStyle(ZMF.gold)
                    }
                    XPBar(fraction: jarvis.activeProgress, height: 4)
                    Text(jarvis.activeStatus).font(ZMF.label(11)).foregroundStyle(ZMF.muted).lineLimit(1)
                }
            }
        }
    }
}

extension UTType {
    static let zmfFountain = UTType(filenameExtension: "fountain") ?? .plainText
    static let cubeLUT = UTType(filenameExtension: "cube") ?? .data
}
