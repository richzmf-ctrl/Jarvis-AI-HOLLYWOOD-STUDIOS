import XCTest
@testable import JarvisCore

final class CompositingTests: XCTestCase {
    /// Green-screen frame with a red "actor" rectangle in the middle.
    func greenScreen() -> RGBAImage {
        var img = RGBAImage(width: 64, height: 64, fill: (0.1, 0.85, 0.15, 1))
        for y in 16..<56 { for x in 24..<40 { img.set(x, y, (0.8, 0.3, 0.25, 1)) } }
        return img
    }

    func testChromaKeySegmentsSubject() {
        let m = Compositor.chromaKey(greenScreen())
        XCTAssertEqual(m[32, 30], 1, accuracy: 0.01)
        XCTAssertEqual(m[4, 4], 0, accuracy: 0.01)
        XCTAssertEqual(m.coverage, Double(16 * 40) / Double(64 * 64), accuracy: 0.01)
        let b = m.bounds()!
        XCTAssertEqual(b.0, 24); XCTAssertEqual(b.1, 16); XCTAssertEqual(b.2, 16); XCTAssertEqual(b.3, 40)
    }

    func testCompositeOntoPlateWithShadowAndOcclusion() {
        let fg = greenScreen()
        let matte = Compositor.refine(Compositor.chromaKey(fg), shrink: 0, feather: 0)
        let plate = RGBAImage(width: 128, height: 96, fill: (0.2, 0.3, 0.6, 1))
        var occ = Matte(width: 128, height: 96)
        for y in 0..<96 { for x in 60..<64 { occ[x, y] = 1 } }     // a doorframe in front of the actor
        let out = Compositor.composite(foreground: fg, matte: matte, plate: plate, placement: .init(x: 30, y: 20, scale: 1.5),
                                       shadow: (6, 4, 0.5, 2), occlusion: occ)
        // Actor centre (fg 32,36 → plate 30+48, 20+54) is red.
        let actor = out.pixel(78, 74)
        XCTAssertGreaterThan(actor.0, 0.7); XCTAssertLessThan(actor.2, 0.35)
        // Far background unchanged.
        XCTAssertEqual(out.pixel(2, 2).2, 0.6, accuracy: 1e-5)
        // Occluder column keeps the plate colour inside the actor's area.
        XCTAssertEqual(out.pixel(62, 60).2, 0.6, accuracy: 1e-5)
        // Contact shadow darkens plate just outside the actor's lower-right edge.
        // Actor spans plate x 66..<90; shadow is offset +6 px → x 92 is shadow, not actor.
        XCTAssertLessThan(out.pixel(92, 60).2, 0.45)
        XCTAssertEqual(out.pixel(100, 60).2, 0.6, accuracy: 1e-5)
    }

    func testLookMatchMovesForegroundTowardPlate() {
        let fg = greenScreen(); let matte = Compositor.chromaKey(fg)
        let warmPlate = RGBAImage(width: 32, height: 32, fill: (0.8, 0.55, 0.3, 1))
        let matched = Compositor.matchLook(foreground: fg, foregroundMatte: matte, plate: warmPlate)
        let before = Compositor.meanColor(fg, matte: matte), after = Compositor.meanColor(matched, matte: matte)
        let plate = Compositor.meanColor(warmPlate)
        func ratio(_ c: (Float, Float, Float)) -> Float { c.0 / max(c.2, 1e-4) }
        XCTAssertLessThan(abs(ratio(after) - ratio(plate)), abs(ratio(before) - ratio(plate)))
    }

    func testSnowIsDeterministicAndRegionLimited() {
        let img = RGBAImage(width: 50, height: 50, fill: (0, 0, 0, 1))
        var window = Matte(width: 50, height: 50)
        for y in 0..<25 { for x in 0..<50 { window[x, y] = 1 } }
        let a = Compositor.snow(img, flakes: 200, seed: 7, region: window), b = Compositor.snow(img, flakes: 200, seed: 7, region: window)
        XCTAssertEqual(a, b)
        var lit = 0, litOutside = 0
        for y in 0..<50 { for x in 0..<50 where a.pixel(x, y).0 > 0.1 { lit += 1; if y >= 26 { litOutside += 1 } } }
        XCTAssertGreaterThan(lit, 50); XCTAssertEqual(litOutside, 0)
    }

    func testPPMRoundTrip() throws {
        let img = greenScreen()
        let back = try RGBAImage.fromPPM(img.ppm())
        XCTAssertEqual(back.width, 64)
        XCTAssertEqual(back.pixel(30, 30).0, 0.8, accuracy: 0.005)
    }
}
