import Foundation
import CryptoKit
import AVFoundation
import JarvisCore

/// Photoreal image models the Model Center can install. Files come from Apple's official Core ML conversions on
/// Hugging Face, downloaded only after the owner authorises it; generation then runs fully on device.
struct ImageModelEntry: Identifiable, Hashable {
    let id: String              // HF repo
    let title: String
    let folder: String          // resource folder inside the repo ("" = root)
    let approxGB: Double
    let license: String
    let memoryNote: String
    var installDir: URL { ImageModelStore.root.appendingPathComponent(id.replacingOccurrences(of: "/", with: "__")) }
    var resourceDir: URL { folder.isEmpty ? installDir : installDir.appendingPathComponent(folder) }

    static let catalog: [ImageModelEntry] = [
        ImageModelEntry(id: "apple/coreml-stable-diffusion-xl-base-ios", title: "Stable Diffusion XL (iOS, mixed-bit)", folder: "", approxGB: 1.6,
                        license: "CreativeML Open RAIL++-M", memoryNote: "Best realism. Needs ~4–6 GB free RAM; may be stopped by iOS without the increased-memory entitlement."),
        ImageModelEntry(id: "apple/coreml-stable-diffusion-2-1-base-palettized", title: "Stable Diffusion 2.1 base (palettized)", folder: "", approxGB: 1.0,
                        license: "CreativeML Open RAIL++-M", memoryNote: "Lower memory, faster, less realistic faces (512×512)."),
    ]
}

enum ImageModelStore {
    static var root: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Models/Image", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
}

@MainActor
final class ImageModelInstaller: ObservableObject {
    @Published var status: String = ""
    @Published var progress: Double = 0
    @Published var busy = false
    @Published var manifestSHA: String?
    private var cancelled = false

    struct TreeItem: Decodable { let type: String; let path: String; let size: Int? }

    func isInstalled(_ m: ImageModelEntry) -> Bool {
        let fm = FileManager.default, r = m.resourceDir
        return (fm.fileExists(atPath: r.appendingPathComponent("Unet.mlmodelc").path) || fm.fileExists(atPath: r.appendingPathComponent("UnetChunk1.mlmodelc").path))
            && fm.fileExists(atPath: r.appendingPathComponent("merges.txt").path) && fm.fileExists(atPath: r.appendingPathComponent(".complete").path)
    }

    func cancel() { cancelled = true }

    /// Lists the repo, picks the compiled resource folder, downloads every file with progress, and records a manifest checksum.
    func install(_ m: ImageModelEntry, gate: NetworkGate) async {
        busy = true; cancelled = false; progress = 0; defer { busy = false }
        do {
            try gate.require(host: "huggingface.co", purpose: .authorisedDownload)
            status = "Listing files…"
            let listURL = URL(string: "https://huggingface.co/api/models/\(m.id)/tree/main?recursive=true")!
            let (data, _) = try await URLSession.shared.data(from: listURL)
            let items = try JSONDecoder().decode([TreeItem].self, from: data).filter { $0.type == "file" }
            // Choose the resource folder: directory containing Unet*.mlmodelc and merges.txt (prefer "compiled", "split_einsum").
            var candidates = Set<String>()
            for it in items {
                for marker in ["/Unet.mlmodelc/", "/UnetChunk1.mlmodelc/"] where it.path.contains(marker) { candidates.insert(String(it.path.components(separatedBy: marker)[0])) }
                if it.path.hasPrefix("Unet.mlmodelc/") || it.path.hasPrefix("UnetChunk1.mlmodelc/") { candidates.insert("") }
            }
            candidates = candidates.filter { c in items.contains { $0.path == (c.isEmpty ? "merges.txt" : c + "/merges.txt") } }
            func score(_ p: String) -> Int { (p.lowercased().contains("compiled") ? 4 : 0) + (p.lowercased().contains("split_einsum") ? 2 : 0) - (p.lowercased().contains("controlnet") ? 10 : 0) }
            guard let folder = candidates.sorted(by: { score($0) > score($1) }).first else {
                throw NSError(domain: "ModelCenter", code: 1, userInfo: [NSLocalizedDescriptionKey: "This repository has no unpacked compiled Core ML resources the app can install."])
            }
            let files = items.filter { folder.isEmpty || $0.path.hasPrefix(folder + "/") }
            let total = max(1, files.reduce(0) { $0 + ($1.size ?? 0) })
            var done = 0
            let base = m.installDir
            for f in files {
                if cancelled { status = "Cancelled"; return }
                let rel = folder.isEmpty ? f.path : String(f.path.dropFirst(folder.count + 1))
                let dest = base.appendingPathComponent(m.folder.isEmpty ? rel : m.folder + "/" + rel)
                try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                if let s = f.size, let a = try? FileManager.default.attributesOfItem(atPath: dest.path), (a[.size] as? Int) == s { done += s; continue }   // resume
                status = "Downloading \(rel)"
                let enc = f.path.split(separator: "/").map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
                let (tmp, resp) = try await URLSession.shared.download(from: URL(string: "https://huggingface.co/\(m.id)/resolve/main/\(enc)")!)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: tmp, to: dest)
                done += f.size ?? 0
                progress = Double(done) / Double(total)
            }
            status = "Verifying…"
            manifestSHA = try Self.manifest(m.resourceDir)
            try Data((manifestSHA ?? "").utf8).write(to: m.resourceDir.appendingPathComponent(".complete"))
            excludeFromBackup(base)
            status = "Installed · manifest sha256 \(manifestSHA!.prefix(12))…"
            progress = 1
        } catch { status = "Install failed: \(error.localizedDescription)" }
    }

    /// SHA-256 over "relative-path:file-sha256" lines (same algorithm as the CI verifier).
    nonisolated static func manifest(_ dir: URL) throws -> String {
        var lines: [String] = []
        let en = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey])
        var paths: [URL] = []
        while let u = en?.nextObject() as? URL { if (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true, u.lastPathComponent != ".complete" { paths.append(u) } }
        for u in paths.sorted(by: { $0.path < $1.path }) {
            let h = try FileHandle(forReadingFrom: u); defer { try? h.close() }
            var sha = CryptoKit.SHA256()
            while let chunk = try h.read(upToCount: 4 << 20), !chunk.isEmpty { sha.update(data: chunk) }
            let rel = String(u.path.dropFirst(dir.path.count + 1))
            lines.append("\(rel):\(sha.finalize().map { String(format: "%02x", $0) }.joined())")
        }
        return CryptoKit.SHA256.hash(data: Data(lines.map { $0 + "\n" }.joined().utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func excludeFromBackup(_ url: URL) { var u = url; var v = URLResourceValues(); v.isExcludedFromBackup = true; try? u.setResourceValues(v) }
}

enum AudioClipLoader {
    /// Reads any AVFoundation-readable audio file into a mono AudioClip.
    static func load(_ url: URL) throws -> AudioClip {
        let f = try AVAudioFile(forReading: url)
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: f.processingFormat.sampleRate, channels: f.processingFormat.channelCount, interleaved: false)!
        guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(f.length)) else { throw CocoaError(.fileReadCorruptFile) }
        try f.read(into: buf)
        let n = Int(buf.frameLength), ch = Int(fmt.channelCount)
        var mono = [Float](repeating: 0, count: n)
        for c in 0..<ch { let p = buf.floatChannelData![c]; for i in 0..<n { mono[i] += p[i] / Float(ch) } }
        return AudioClip(samples: mono, sampleRate: Int(fmt.sampleRate))
    }
}
