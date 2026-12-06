import XCTest
@testable import JarvisCore

final class MusicTests: XCTestCase {
    func testComposeAndRenderRealAudio() throws {
        let score = Composer.compose(CompositionRequest(title: "Under the Mistletoe — Main Title", mood: .christmas, durationSeconds: 12, seed: 7))
        XCTAssertGreaterThan(score.tracks.count, 3)
        XCTAssertTrue(score.tracks.contains { $0.instrument == .jingle })
        XCTAssertEqual(score.seconds, 12, accuracy: 3)
        let r = Synthesizer.render(score)
        XCTAssertGreaterThan(r.rms, 0.02, "audio must not be silent")
        XCTAssertEqual(r.peak, 0.89, accuracy: 0.01)
        let wav = Synthesizer.wav(r)
        XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: wav[8..<12], as: UTF8.self), "WAVE")
        XCTAssertEqual(wav.count, 44 + r.left.count * 4)
    }

    func testDeterministicSeedsAndDistinctMoods() {
        let a = Composer.compose(CompositionRequest(title: "X", mood: .horror, durationSeconds: 8, seed: 1))
        let b = Composer.compose(CompositionRequest(title: "X", mood: .horror, durationSeconds: 8, seed: 1))
        let c = Composer.compose(CompositionRequest(title: "X", mood: .horror, durationSeconds: 8, seed: 2))
        XCTAssertEqual(a, b); XCTAssertNotEqual(a.tracks.map(\.notes), c.tracks.map(\.notes))
        XCTAssertLessThan(Composer.compose(CompositionRequest(title: "X", mood: .horror, durationSeconds: 8)).tempo,
                          Composer.compose(CompositionRequest(title: "X", mood: .action, durationSeconds: 8)).tempo)
        XCTAssertEqual(Composer.leitmotif(for: "Beau"), Composer.leitmotif(for: "BEAU"))
        XCTAssertNotEqual(Composer.leitmotif(for: "Beau"), Composer.leitmotif(for: "Oliver"))
    }

    func testMIDIExportAndLoopAndSoundtrack() {
        let s = Composer.compose(CompositionRequest(title: "Theme", mood: .superhero, durationSeconds: 6))
        let midi = MIDIWriter.smf(s)
        XCTAssertEqual(String(decoding: midi.prefix(4), as: UTF8.self), "MThd")
        XCTAssertEqual(midi.count(of: Array("MTrk".utf8)), s.tracks.count + 1)
        let loop = Synthesizer.render(Composer.compose(CompositionRequest(title: "Bed", mood: .ambient, durationSeconds: 8, loopable: true)), loopable: true)
        XCTAssertGreaterThan(loop.rms, 0.01)
        let bed = SoundtrackBuilder.render(cues: [SoundtrackCue(label: "1", start: 0, duration: 4, mood: .romantic),
                                                  SoundtrackCue(label: "2", start: 4, duration: 4, mood: .action)], title: "SM")
        XCTAssertEqual(bed.seconds, 9, accuracy: 0.1)
        XCTAssertGreaterThan(bed.rms, 0.02)
    }
}

extension Data {
    func count(of needle: [UInt8]) -> Int {
        var n = 0, i = startIndex
        while let r = self[i...].firstRange(of: needle) { n += 1; i = r.upperBound }
        return n
    }
}
