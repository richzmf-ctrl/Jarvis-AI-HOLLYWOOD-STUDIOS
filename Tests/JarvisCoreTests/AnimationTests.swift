import XCTest
@testable import JarvisCore

final class AnimationTests: XCTestCase {
    /// Synthetic "speech": voiced bursts (one per syllable) separated by silence.
    func speech(bursts: [(Double, Double)], total: Double, sr: Int = 16_000) -> AudioClip {
        var s = [Float](repeating: 0, count: Int(total * Double(sr)))
        for (a, b) in bursts { for i in Int(a * Double(sr))..<min(s.count, Int(b * Double(sr))) {
            let t = Double(i) / Double(sr); s[i] = Float(0.5 * sin(2 * .pi * 180 * t) + 0.2 * sin(2 * .pi * 540 * t)) } }
        return AudioClip(samples: s, sampleRate: sr)
    }

    func testVisemesAndSyllables() {
        XCTAssertEqual(Phonemizer.visemes(for: "map").first, .MBP)
        XCTAssertTrue(Phonemizer.visemes(for: "five").contains(.FV))
        XCTAssertEqual(Phonemizer.visemes(for: "the").first, .TH)
        XCTAssertEqual(Phonemizer.syllables("mistletoe"), 3)
        XCTAssertEqual(Phonemizer.syllables("swim"), 1)
    }

    func testWavRoundTripAndVoiceActivity() throws {
        let clip = speech(bursts: [(0.2, 0.6), (1.0, 1.5)], total: 2)
        let wav = Synthesizer.wav(left: clip.samples, right: nil, sampleRate: 16_000)
        let back = try AudioClip.wav(wav)
        XCTAssertEqual(back.sampleRate, 16_000); XCTAssertEqual(back.samples.count, clip.samples.count)
        let a = SpeechAnalysis.analyse(back)
        XCTAssertEqual(a.voiced.count, 2)
        XCTAssertEqual(a.voiced[0].start, 0.2, accuracy: 0.03); XCTAssertEqual(a.voiced[1].end, 1.5, accuracy: 0.03)
    }

    func testMouthFollowsSpeechAndClosesInSilence() {
        let clip = speech(bursts: [(0.1, 0.5), (0.9, 1.4)], total: 1.8)
        let tr = LipSyncTrack.build(text: "Hello there", audio: clip)
        XCTAssertEqual(tr.wordOnsets.count, 2)
        XCTAssertEqual(tr.wordOnsets[1], 0.9, accuracy: 0.05, "second word starts at the second voiced segment")
        XCTAssertEqual(tr.pose(at: 0.7).open, 0, "mouth closed during the pause")
        XCTAssertEqual(tr.pose(at: 1.6).open, 0, "mouth closed after speech")
        let opens = stride(from: 0.12, to: 0.48, by: 0.02).map { tr.pose(at: $0).open }
        XCTAssertGreaterThan(opens.max()!, 0.3, "mouth opens while speaking")
    }

    func testConversationRendersDistinctFramesWithSyncedMouths() {
        let a = ActorAppearance.from(name: "Nova Reyes", hair: "long curly black", wardrobe: ["red jacket", "black"])
        let b = ActorAppearance.from(name: "Kai Brooks", hair: "short blond", wardrobe: ["navy jacket"])
        XCTAssertEqual(a, ActorAppearance.from(name: "Nova Reyes", hair: "long curly black", wardrobe: ["red jacket", "black"]), "appearance is reproducible")
        XCTAssertEqual(a.top, ActorAppearance.cloth["red"], "first-mentioned colour is the main costume colour")
        let l0 = speech(bursts: [(0.05, 0.5), (0.6, 1.0)], total: 1.1), l1 = speech(bursts: [(0.05, 0.8)], total: 0.9)
        let spec = AnimatedSceneSpec(width: 192, height: 108, fps: 12, set: .poolDeck, performers: [
            PerformerSpec(appearance: a, x: 0.35, seed: 1), PerformerSpec(appearance: b, x: 0.65, seed: 2)],
            lines: [DialogueLineSpec(performer: 0, text: "Stay for the race", audio: l0, start: 0.5),
                    DialogueLineSpec(performer: 1, text: "Only for you", audio: l1, start: 1.8, emotion: .happy)], tail: 0.5)
        let anim = SceneAnimator(spec)
        XCTAssertEqual(anim.frameCount, Int((spec.duration * 12).rounded(.up)))
        XCTAssertEqual(anim.activeLine(at: 0.7), 0); XCTAssertEqual(anim.activeLine(at: 2.0), 1); XCTAssertNil(anim.activeLine(at: 1.65))
        XCTAssertGreaterThan(stride(from: 0.6, to: 1.4, by: 0.02).map { anim.mouthOpen(performer: 0, at: $0) }.max()!, 0.25)
        XCTAssertEqual(stride(from: 0.6, to: 1.4, by: 0.02).map { anim.mouthOpen(performer: 1, at: $0) }.max()!, 0, "listener's mouth stays closed")
        XCTAssertGreaterThan(stride(from: 1.9, to: 2.5, by: 0.02).map { anim.mouthOpen(performer: 1, at: $0) }.max()!, 0.25)
        XCTAssertNotEqual(anim.shot(at: 0.6), anim.shot(at: 2.0), "camera cuts to the second speaker")
        let f0 = anim.renderFrame(2), f1 = anim.renderFrame(24)
        XCTAssertNotEqual(f0.pixels, f1.pixels)
        let audio = anim.mixedAudio()
        XCTAssertEqual(audio.duration, spec.duration, accuracy: 0.01)
        XCTAssertGreaterThan(audio.samples.map(abs).max()!, 0.1)
    }

    func testWalkCycleMovesPerformer() {
        let a = ActorAppearance.from(name: "Runner")
        let spec = AnimatedSceneSpec(width: 160, height: 90, performers: [PerformerSpec(appearance: a, x: 0.2, moves: [Move(start: 0, end: 2, fromX: 0.1, toX: 0.9, pose: .run)])], lines: [], tail: 0.2)
        let anim = SceneAnimator(spec)
        XCTAssertEqual(anim.state(performer: 0, at: 1).pose, .run)
        XCTAssertEqual(anim.state(performer: 0, at: 2.1).pose, .stand)
        XCTAssertGreaterThan(anim.state(performer: 0, at: 1).facing, 0)
    }
}
