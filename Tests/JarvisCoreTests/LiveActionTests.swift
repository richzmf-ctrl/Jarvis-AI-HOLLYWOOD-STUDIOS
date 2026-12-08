import XCTest
@testable import JarvisCore

final class FilmLookTests: XCTestCase {
    func testNaturalIsCloseToIdentityAndRampIsMonotonic() {
        let look = FilmLook.prestigeDrama
        var last = -1.0
        for i in 0...20 {
            let v = Double(i) / 20, o = look.apply((v, v, v))
            let L = 0.2126 * o.0 + 0.7152 * o.1 + 0.0722 * o.2
            XCTAssertGreaterThanOrEqual(L, last - 1e-9, "grey ramp stays monotonic"); last = L
        }
        let k = look.apply((0, 0, 0)); XCTAssertGreaterThan(0.2126 * k.0 + 0.7152 * k.1 + 0.0722 * k.2, 0.02, "blacks are lifted (soft film blacks)")
        XCTAssertLessThan(look.apply((1, 1, 1)).1, 1.0001)
    }

    func testSplitToningAndSkinProtection() {
        let look = FilmLook.prestigeDrama
        let shadow = look.apply((0.12, 0.12, 0.12)), high = look.apply((0.85, 0.85, 0.85))
        XCTAssertGreaterThan(shadow.2, shadow.0, "teal shadows")
        XCTAssertGreaterThan(high.0, high.2, "warm highlights")
        // A typical skin tone keeps its hue within a few degrees and does not lose saturation.
        func hue(_ c: (Double, Double, Double)) -> Double {
            let mx = max(c.0, c.1, c.2), mn = min(c.0, c.1, c.2), d = mx - mn
            var h = mx == c.0 ? 60 * ((c.1 - c.2) / d) : mx == c.1 ? 60 * ((c.2 - c.0) / d + 2) : 60 * ((c.0 - c.1) / d + 4)
            if h < 0 { h += 360 }; return h
        }
        let skin = (0.78, 0.57, 0.46), out = look.apply(skin)
        XCTAssertEqual(hue(out), hue(skin), accuracy: 6)
        let sIn = (0.78 - 0.46) / 0.78, sOut = (max(out.0, out.1, out.2) - min(out.0, out.1, out.2)) / max(out.0, out.1, out.2)
        XCTAssertGreaterThan(sOut, sIn * 0.9)
        // A saturated non-skin colour is desaturated by the look's 0.92 saturation.
        let blue = look.apply((0.1, 0.3, 0.9))
        XCTAssertLessThan((blue.2 - blue.0), 0.8)
    }

    func testLUTLayout() {
        let n = 9, lut = FilmLook.goldenHour.lut(size: n)
        XCTAssertEqual(lut.count, n * n * n * 4)
        // Entry for (r=1, g=0, b=0) sits at index 1*(n-1)... red fastest.
        let o = FilmLook.goldenHour.apply((1, 0, 0))
        XCTAssertEqual(Double(lut[(n - 1) * 4]), o.0, accuracy: 1e-6)
        XCTAssertEqual(lut[3], 1)
    }
}

final class CloneCinemaTests: XCTestCase {
    let fountain = """
    INT. GRAND HALL - EVENING

    Soft light through tall windows.

    NOVA
    (softly)
    I didn't think you would actually come tonight.

    KAI
    I almost didn't. But I owed you an answer, and I have been thinking about it every single day since you left the city.

    NOVA
    Then tell me.

    INT. GARDEN - NIGHT

    KAI
    It was always yes.
    """

    func testScenesParseWithEmotion() {
        let s = CloneCinema.scenes(fountain: fountain)
        XCTAssertEqual(s.count, 2)
        XCTAssertEqual(s[0].characters, ["NOVA", "KAI"])
        XCTAssertEqual(s[0].lines[0].emotion, .tender)
        XCTAssertEqual(s[1].lines.count, 1)
    }

    func testCoverageGrammar() {
        let scene = CloneCinema.scenes(fountain: fountain)[0]
        let plan = CloneCinema.plan(scene, speech: [2.4, 6.0, 1.1])
        // Contiguous picture: no gaps or overlaps, from 0 to the end.
        XCTAssertEqual(plan.shots.first!.start, 0)
        for (a, b) in zip(plan.shots, plan.shots.dropFirst()) { XCTAssertEqual(a.end, b.start, accuracy: 1e-9) }
        XCTAssertEqual(plan.shots.last!.end, plan.duration, accuracy: 1e-9)
        XCTAssertEqual(plan.shots.map(\.kind), [.establishing, .twoShot, .single, .reaction, .single, .single])
        // J-cut: picture cuts 0.25 s after each line's audio starts.
        XCTAssertEqual(plan.shots[1].start, plan.dialogue[0].start + 0.25, accuracy: 1e-9)
        // The reaction shows the listener while the speaker's audio continues.
        XCTAssertEqual(plan.shots[3].subjects, ["NOVA"]); XCTAssertNil(plan.shots[3].speaker)
        XCTAssertLessThan(plan.shots[3].end, plan.dialogue[1].start + plan.dialogue[1].duration)
        // Screen direction: Nova always frame-left of centre, Kai frame-right.
        for s in plan.shots where s.subjects == ["NOVA"] { XCTAssertLessThan(s.positions[0], 0.5) }
        for s in plan.shots where s.subjects == ["KAI"] { XCTAssertGreaterThan(s.positions[0], 0.5) }
        // Dialogue never overlaps.
        for (a, b) in zip(plan.dialogue, plan.dialogue.dropFirst()) { XCTAssertLessThanOrEqual(a.start + a.duration, b.start) }
        XCTAssertEqual(CloneCinema.cue(for: "KAI", at: plan.dialogue[1].start + 1, in: plan)?.lineIndex, 1)
        XCTAssertNil(CloneCinema.cue(for: "NOVA", at: plan.dialogue[1].start + 1, in: plan))
    }

    func testSingleCharacterScene() {
        let plan = CloneCinema.plan(CloneCinema.scenes(fountain: fountain)[1], speech: [1.5])
        XCTAssertEqual(plan.shots.map(\.kind), [.establishing, .single])
        XCTAssertEqual(plan.shots[1].positions, [0.5], accuracy: 0)
    }
}

private func XCTAssertEqual(_ a: [Double], _ b: [Double], accuracy: Double, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line) }
}
