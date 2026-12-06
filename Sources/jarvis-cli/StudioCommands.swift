import Foundation
import JarvisCore

enum StudioCommands {
    static func size() -> (Int, Int) {
        let s = (option("--size") ?? "1280x720").split(separator: "x").compactMap { Int($0) }
        return s.count == 2 ? (s[0], s[1]) : (1280, 720)
    }

    static func handle(_ command: String, store: ProjectStore, queue: JobQueue, forge: SkillForge, gate: NetworkGate, services: MediaServices) throws -> Bool {
        switch command {
        case "pack-build":
            // Builds the starter world-template pack + catalog with real SHA-256s: jarvis-cli pack-build <repo-raw-base-url> <out-dir>
            let base = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : ""
            let out = URL(fileURLWithPath: CommandLine.arguments.count > 3 ? CommandLine.arguments[3] : "packs")
            let specs: [(String, String, [String])] = [
                ("Volcano Eruption", "Two explorers run across a desert canyon at sunset as an explosion erupts with fire and smoke", ["volcano", "eruption", "lava", "explosion"]),
                ("Haunted Castle Night", "A lone hero walks toward a castle tower in a foggy forest at night with fireflies and magic", ["haunted", "castle", "ghost", "spooky"]),
                ("Space Port", "Two pilots walk past a spaceship on an alien world at dawn with dust and an energy beam", ["space", "spaceship", "alien", "planet", "pilot"]),
                ("Winter Village", "Two friends walk through a snowy village with houses and lamps at night as snow falls", ["winter", "village", "christmas", "holiday", "snow"]),
                ("Beach Celebration", "Three friends dance on the beach at sunset by a campfire", ["beach", "party", "celebration", "summer"]),
                ("Rooftop Duel", "Two rivals fight on a city rooftop at night in the rain with sparks", ["duel", "rooftop", "rivals", "showdown"]),
            ]
            let packID = "zmf-world-templates-core"
            let dir = out.appendingPathComponent(packID)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var files: [PackFile] = []
            let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys, .prettyPrinted]
            for (title, prompt, keys) in specs {
                var r = WorldDirector.plan(prompt: prompt); r.title = title
                r.notes = ["ZMF starter template"]
                let t = WorldTemplate(id: title.lowercased().replacingOccurrences(of: " ", with: "-"), title: title, keywords: keys, recipe: r)
                let data = try enc.encode(t)
                let name = "\(t.id).json"
                try data.write(to: dir.appendingPathComponent(name))
                files.append(PackFile(path: name, url: base.isEmpty ? nil : "\(base)/\(packID)/\(name)", sha256: SHA256.hex(data), bytes: data.count, role: .worldTemplate))
            }
            let pack = CapabilityPack(id: packID, version: "1.0.0", title: "World Templates · Core", summary: "Six ready-made 3D worlds with cast, action, VFX and camera coverage.",
                                      provides: specs.map { "world.template." + $0.0.lowercased().replacingOccurrences(of: " ", with: "-") }, license: "ZMF Hollywood Studios",
                                      author: "ZMF Hollywood Studios", files: files)
            let catalog = PackCatalog(schema: 1, packs: [pack], appUpdates: ["releases": "https://github.com/richzmf-ctrl/Jarvis-AI-HOLLYWOOD-STUDIOS/releases"])
            try enc.encode(catalog).write(to: out.appendingPathComponent("catalog.json"))
            print("Wrote \(files.count) templates and catalog.json to \(out.path)")
            return true
        case "actor-demo":
            guard CompanionTTS.available() else { fail("espeak-ng not installed — the demo needs a local TTS voice") }
            let outPath = option("--out") ?? "actor-demo.mp4"
            let (w, h) = size()
            let dir = URL(fileURLWithPath: outPath).deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let nova = ActorAppearance.from(name: "Nova Reyes", appearance: "medium", hair: "long curly black", eyeColor: "brown", wardrobe: ["red jacket", "black", "gold"], heightCm: 168, build: "slim")
            let kai = ActorAppearance.from(name: "Kai Brooks", appearance: "fair", hair: "short swept blond", eyeColor: "blue", wardrobe: ["navy team jacket", "grey", "white"], heightCm: 183, build: "athletic")
            let script: [(Int, String, Emotion)] = [
                (1, "You came back. I didn't think you would.", .surprised),
                (0, "I said I'd be here before the lights came on. So here I am.", .tender),
                (1, "Then stay for the race tomorrow. Watch me win it.", .happy),
                (0, "Only if you promise to lose gracefully.", .happy),
            ]
            let voices = [CompanionTTS.Voice(name: "en-us+f3", pitch: 55, speed: 150), CompanionTTS.Voice(name: "en-us+m3", pitch: 38, speed: 145)]
            var lines: [DialogueLineSpec] = [], t = 1.2
            for (i, (who, text, emo)) in script.enumerated() {
                let clip = try CompanionTTS.speak(text, voice: voices[who], to: dir.appendingPathComponent("line\(i).wav"))
                lines.append(DialogueLineSpec(performer: who, text: text, audio: clip, start: t, emotion: emo))
                t += clip.duration + 0.45
                try? FileManager.default.removeItem(at: dir.appendingPathComponent("line\(i).wav"))
            }
            let performers = [
                PerformerSpec(appearance: nova, x: 0.36, facing: 0.6, moves: [Move(start: 0, end: 1.1, fromX: 0.12, toX: 0.36)], seed: 11),
                PerformerSpec(appearance: kai, x: 0.64, facing: -0.6, seed: 23),
            ]
            let spec = AnimatedSceneSpec(width: w, height: h, fps: 24, set: SetStyle(rawValue: option("--set") ?? "poolDeck") ?? .poolDeck,
                                         light: RGB(1, 0.97, 0.92), snow: flag("--snow"), performers: performers, lines: lines, tail: 1.2,
                                         foregroundOcclusion: true, title: option("--title"))
            let anim = SceneAnimator(spec)
            let music = flag("--music") ? Synthesizer.render(Composer.compose(CompositionRequest(title: "Lane Four", mood: .romantic, durationSeconds: spec.duration, seed: 4))) : nil
            let start = Date()
            let file = try anim.render(to: try FFmpegFrameSink(out: URL(fileURLWithPath: outPath), width: w, height: h, fps: 24),
                                       music: music.map { AudioClip(samples: $0.left, sampleRate: Synthesizer.sampleRate) })
            // Measured sync: correlation between rendered mouth openness and the speech envelope.
            var mouth: [Double] = [], env: [Double] = []
            for f in 0..<anim.frameCount {
                let tt = Double(f) / 24
                if let li = anim.activeLine(at: tt) { mouth.append(anim.mouthOpen(performer: lines[li].performer, at: tt)); env.append(LipSyncTrack.build(text: lines[li].text, audio: lines[li].audio).analysis.level(at: tt - lines[li].start)) }
            }
            let pr = try FFmpeg.probe(file)
            out("Rendered \(file.path): \(pr.width)x\(pr.height) @ \(pr.fps) fps, \(String(format: "%.2f", pr.duration)) s, audio: \(pr.hasAudio ? "yes" : "no"), \(anim.frameCount) frames in \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
            out("Lip-sync: \(lines.count) lines, 2 original characters (Nova Reyes, Kai Brooks); mouth/speech-envelope correlation r = \(String(format: "%.2f", correlation(mouth, env)))")
            return true
        default:
            return false
        }
    }

    static func correlation(_ a: [Double], _ b: [Double]) -> Double {
        let n = Double(min(a.count, b.count)); guard n > 2 else { return 0 }
        let ma = a.reduce(0, +) / n, mb = b.reduce(0, +) / n
        var num = 0.0, da = 0.0, db = 0.0
        for i in 0..<Int(n) { num += (a[i] - ma) * (b[i] - mb); da += (a[i] - ma) * (a[i] - ma); db += (b[i] - mb) * (b[i] - mb) }
        return num / max(1e-9, sqrt(da * db))
    }
}
