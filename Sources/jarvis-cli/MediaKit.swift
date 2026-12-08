import Foundation
import JarvisCore

/// Streams RGBA frames into ffmpeg (rawvideo over stdin) and muxes the dialogue/music track.
final class FFmpegFrameSink: FrameSink {
    let out: URL, width: Int, height: Int, fps: Double, crf: Int
    private let process = Process()
    private let stdin = Pipe()
    private let silent: URL
    private var buffer = Data()
    init(out: URL, width: Int, height: Int, fps: Double, crf: Int = 20) throws {
        self.out = out; self.width = width; self.height = height; self.fps = fps; self.crf = crf
        silent = out.deletingPathExtension().appendingPathExtension("video-only.mp4")
        try? FileManager.default.removeItem(at: silent)
        guard let exe = FFmpeg.which("ffmpeg") else { throw FFmpeg.Failure(description: "ffmpeg not found") }
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = ["-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", "\(width)x\(height)", "-r", String(fps), "-i", "-",
                             "-c:v", "libx264", "-preset", "veryfast", "-crf", String(crf), "-pix_fmt", "yuv420p", silent.path]
        process.standardInput = stdin
        process.standardError = FileHandle.standardError
        try process.run()
        buffer.reserveCapacity(width * height * 3)
    }
    func append(_ frame: RGBAImage, index: Int) throws {
        buffer.removeAll(keepingCapacity: true)
        for i in 0..<(frame.width * frame.height) {
            for c in 0..<3 { buffer.append(UInt8(max(0, min(255, frame.pixels[i * 4 + c] * 255)))) }
        }
        try stdin.fileHandleForWriting.write(contentsOf: buffer)
    }
    func finish(audio: AudioClip?) throws -> URL {
        try stdin.fileHandleForWriting.close()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw FFmpeg.Failure(description: "ffmpeg encode failed") }
        try? FileManager.default.removeItem(at: out)
        if let a = audio {
            let wav = out.deletingPathExtension().appendingPathExtension("mix.wav")
            try Synthesizer.wav(left: a.samples, right: nil, sampleRate: a.sampleRate).write(to: wav)
            try FFmpeg.run("ffmpeg", ["-y", "-loglevel", "error", "-i", silent.path, "-i", wav.path, "-c:v", "copy", "-c:a", "aac", "-b:a", "160k", "-shortest", out.path])
            try? FileManager.default.removeItem(at: wav)
            try? FileManager.default.removeItem(at: silent)
        } else {
            try FileManager.default.moveItem(at: silent, to: out)
        }
        return out
    }
}

/// Local text-to-speech on the companion: eSpeak NG (GPL-3, owner-installed). This is ordinary synthetic
/// speech — never presented as voice cloning.
enum CompanionTTS {
    struct Voice { var name: String; var pitch: Int; var speed: Int }
    static func available() -> Bool { FFmpeg.which("espeak-ng") != nil }
    static func speak(_ text: String, voice: Voice, to url: URL) throws -> AudioClip {
        try FFmpeg.run("espeak-ng", ["-v", voice.name, "-p", String(voice.pitch), "-s", String(voice.speed), "-w", url.path, text])
        return try AudioClip.wav(Data(contentsOf: url))
    }
}

enum ImageIO {
    /// Writes PNG via ffmpeg (core images are float RGBA).
    static func png(_ img: RGBAImage, to url: URL) throws {
        let ppm = url.deletingPathExtension().appendingPathExtension("ppm")
        try img.ppm().write(to: ppm)
        try FFmpeg.run("ffmpeg", ["-y", "-loglevel", "error", "-i", ppm.path, url.path])
        try? FileManager.default.removeItem(at: ppm)
    }
    static func load(_ url: URL, width: Int, height: Int) throws -> RGBAImage {
        let ppm = FileManager.default.temporaryDirectory.appendingPathComponent("load-\(UUID().uuidString).ppm")
        try FFmpeg.run("ffmpeg", ["-y", "-loglevel", "error", "-i", url.path, "-vf", "scale=\(width):\(height)", "-frames:v", "1", ppm.path])
        defer { try? FileManager.default.removeItem(at: ppm) }
        return try RGBAImage.fromPPM(Data(contentsOf: ppm))
    }
}
