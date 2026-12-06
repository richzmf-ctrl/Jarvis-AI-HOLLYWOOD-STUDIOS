import XCTest
@testable import JarvisCore

final class PhotorealTests: XCTestCase {
    func syntheticFace() -> (RGBAImage, FaceLandmarks) {
        var cv = Canvas(width: 240, height: 240, fill: RGB(0.3, 0.25, 0.2))
        cv.fill(Canvas.ellipse(120, 120, 60, 80), RGB(0.85, 0.68, 0.56))
        cv.fill(Canvas.ellipse(95, 100, 10, 5), RGB(0.2, 0.15, 0.1)); cv.fill(Canvas.ellipse(145, 100, 10, 5), RGB(0.2, 0.15, 0.1))
        cv.fill(Canvas.ellipse(120, 160, 22, 7), RGB(0.7, 0.35, 0.35))
        func ring(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double) -> [Point2] { Canvas.ellipse(cx, cy, rx, ry, segments: 12) }
        let lm = FaceLandmarks(faceBox: [60, 40, 120, 160], outerLips: ring(120, 160, 22, 7), innerLips: ring(120, 160, 16, 2),
                               leftEye: ring(95, 100, 10, 5), rightEye: ring(145, 100, 10, 5),
                               faceContour: (0...10).map { i in let a = Double.pi * Double(i) / 10; return Point2(120 - 60 * cos(a), 120 + 80 * sin(a)) })
        return (cv.image, lm)
    }

    func lum(_ img: RGBAImage, _ x: Int, _ y: Int) -> Float { let p = img.pixel(x, y); return (p.0 + p.1 + p.2) / 3 }

    func testRestFrameIsIdentityAwayFromHeadAndMouthOpensWhenSpeaking() {
        let (img, lm) = syntheticFace()
        let perf = PhotorealPerformer(portrait: img, landmarks: lm)
        let rest = perf.render(.init(mouth: .rest, blink: 0, nod: 0, t: 0))
        XCTAssertEqual(rest.pixel(5, 5).0, img.pixel(5, 5).0, accuracy: 1e-6)
        let open = perf.render(.init(mouth: MouthPose(viseme: .AI, open: 0.9, width: 0.6, round: 0, teeth: true), blink: 0, nod: 0, t: 0))
        // Just below the lip line becomes the dark mouth interior; teeth appear near the top of the opening.
        XCTAssertLessThan(lum(open, 120, 166), lum(img, 120, 166) - 0.2)
        XCTAssertGreaterThan((158...166).map { lum(open, 120, $0) }.max()!, 0.7)
        // Chin moved down: skin now covers where background used to be just under the chin.
        XCTAssertGreaterThan(lum(open, 120, 203), lum(img, 120, 203) + 0.1)
    }

    func testBlinkCoversEyesWithSkin() {
        let (img, lm) = syntheticFace()
        let closed = PhotorealPerformer(portrait: img, landmarks: lm).render(.init(mouth: .rest, blink: 1, nod: 0, t: 0))
        XCTAssertGreaterThan(lum(closed, 95, 98), lum(img, 95, 98) + 0.3)
    }

    func testLikenessGuard() {
        XCTAssertNotNil(LikenessGuard.check("a woman who looks like the actress from that show"))
        XCTAssertNil(LikenessGuard.check(PortraitPrompt.make(age: "30-year-old", gender: "man", look: "red hair", wardrobe: "grey coat", setting: "train station").prompt))
    }
}
