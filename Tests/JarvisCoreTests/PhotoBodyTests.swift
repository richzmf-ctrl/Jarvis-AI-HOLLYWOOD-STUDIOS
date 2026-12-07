import XCTest
@testable import JarvisCore

/// Synthetic A-pose silhouette (no real person): head, torso, arms out, two legs. 1 px = 0.5 cm at 1.75 m.
func syntheticFrontMask(w: Int = 240, h: Int = 380) -> PersonMask {
    func seg(_ px: Double, _ py: Double, _ ax: Double, _ ay: Double, _ bx: Double, _ by: Double, _ r: Double) -> Bool {
        let dx = bx - ax, dy = by - ay, l2 = dx * dx + dy * dy
        let t = max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / l2))
        let qx = ax + t * dx - px, qy = ay + t * dy - py
        return qx * qx + qy * qy <= r * r
    }
    return PersonMask(width: w, height: h) { x, y in
        let px = Double(x), py = Double(y), c = 120.0
        let top = 20.0
        if pow((px - c) / 19, 2) + pow((py - (top + 24)) / 24, 2) <= 1 { return true }                      // head
        if seg(px, py, c, top + 45, c, top + 60, 9) { return true }                                          // neck
        if seg(px, py, c, top + 80, c, top + 160, 34) { return true }                                        // torso
        for s in [-1.0, 1.0] {
            if seg(px, py, c + s * 38, top + 68, c + s * 75, top + 175, 10) { return true }                  // arm
            if seg(px, py, c + s * 18, top + 180, c + s * 22, top + 345, 15) { return true }                 // leg
        }
        return false
    }
}

final class PhotoBodyTests: XCTestCase {
    func testMaskUtilities() {
        var m = syntheticFrontMask()
        m.bits[5] = true   // speck
        let clean = m.largestComponent()
        XCTAssertFalse(clean[5, 0]); XCTAssertTrue(clean[120, 44])
        let b = clean.bounds!
        XCTAssertEqual(b.y0, 20); XCTAssertGreaterThan(b.y1, 360)
    }

    func testBuildsClosedOutwardFacingBody() throws {
        let H = 1.75
        let mesh = try XCTUnwrap(PhotoBodyBuilder.build(front: syntheticFrontMask().largestComponent(), heightM: H))
        XCTAssertGreaterThan(mesh.triangleCount, 2000)
        let ys = mesh.positions.map(\.y)
        XCTAssertEqual(ys.max()!, H, accuracy: 0.04); XCTAssertEqual(ys.min()!, 0, accuracy: 0.04)
        // Normals point away from the body axis (outward) for nearly all torso vertices.
        let torso = mesh.positions.indices.filter { abs(mesh.positions[$0].y - 1.2) < 0.1 && abs(mesh.positions[$0].x) < 0.1 }
        XCTAssertFalse(torso.isEmpty)
        let outward = torso.filter { i in let p = mesh.positions[i], n = mesh.normals[i]; return n.x * p.x + n.z * p.z > 0 }.count
        XCTAssertGreaterThan(Double(outward) / Double(torso.count), 0.9)
        // UVs in the atlas; front-facing vertices (n.z > 0.5) use the front panel.
        XCTAssertTrue(mesh.uvs.allSatisfy { $0.u >= 0 && $0.u <= 1 && $0.v >= -0.01 && $0.v <= 1.01 })
        let fronts = mesh.normals.indices.filter { mesh.normals[$0].z > 0.5 }
        XCTAssertGreaterThan(Double(fronts.filter { mesh.uvs[$0].u <= 0.5 }.count) / Double(fronts.count), 0.95)
        // Closed surface: every edge shared by exactly two triangles (positions welded across the UV seam).
        func k(_ i: UInt32) -> String { let p = mesh.positions[Int(i)]; return String(format: "%.5f,%.5f,%.5f", p.x, p.y, p.z) }
        var edges: [String: Int] = [:]
        for t in stride(from: 0, to: mesh.indices.count, by: 3) {
            let v = [k(mesh.indices[t]), k(mesh.indices[t + 1]), k(mesh.indices[t + 2])]
            for (a, b) in [(0, 1), (1, 2), (2, 0)] { edges[[v[a], v[b]].sorted().joined(separator: "|"), default: 0] += 1 }
        }
        let open = edges.values.filter { $0 != 2 }.count
        XCTAssertLessThan(Double(open) / Double(edges.count), 0.01, "surface is (almost) watertight")
        // The rig pipeline accepts it: weights for every vertex.
        let s = BindSkeleton.proportional(height: H, armAngleDeg: 20)
        XCTAssertEqual(AutoRig.weights(vertices: mesh.positions, skeleton: s).indices.count, mesh.positions.count)
    }

    func testSideMaskSetsTorsoDepth() throws {
        let H = 1.75, front = syntheticFrontMask()
        // Side silhouette: a slab 0.30 m deep (60 px) for the whole body height.
        let side = PersonMask(width: 200, height: 380) { x, y in y >= 20 && y <= 365 && x >= 70 && x < 130 }
        func depthAt(_ m: BodyMesh) -> Double {
            let zs = m.positions.filter { abs($0.y - 1.15) < 0.03 && abs($0.x) < 0.05 }.map(\.z)
            return zs.max()! - zs.min()!
        }
        let plain = try XCTUnwrap(PhotoBodyBuilder.build(front: front, heightM: H))
        let deep = try XCTUnwrap(PhotoBodyBuilder.build(front: front, side: side, heightM: H))
        XCTAssertEqual(depthAt(deep), 0.30, accuracy: 0.05)
        XCTAssertLessThan(depthAt(plain), 0.27)
    }

    func testChooseViewsFromTurnaround() {
        let samples: [(index: Int, shoulderDX: Double, nose: Double)] = [(0, 0.20, 0.9), (1, 0.12, 0.8), (2, 0.01, 0.4), (3, -0.15, 0.0), (4, -0.21, 0.02), (5, 0.18, 0.95)]
        let v = PhotoBodyBuilder.chooseViews(samples)
        XCTAssertEqual(v.front, 0); XCTAssertEqual(v.back, 4); XCTAssertEqual(v.side, 2)
    }
}

final class CloneLibraryTests: XCTestCase {
    func testConsentIsMandatoryAndCastingUsesRelativePaths() throws {
        let docs = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let lib = CloneLibrary(root: docs.appendingPathComponent("Clones"))
        let build = docs.appendingPathComponent("build"); try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
        let model = build.appendingPathComponent("clone.usdz"); try Data([1, 2, 3]).write(to: model)
        try Data([9]).write(to: build.appendingPathComponent("clone-texture.png"))
        XCTAssertThrowsError(try lib.add(name: "Kai", heightM: 1.8, consent: nil, consentNote: "", method: .photos, modelAt: model)) { XCTAssertEqual($0 as? CloneError, .consentRequired) }
        XCTAssertThrowsError(try lib.add(name: "Kai", heightM: 1.8, consent: .writtenConsent, consentNote: " ", method: .photos, modelAt: model))
        XCTAssertThrowsError(try lib.add(name: "Kai", heightM: 4, consent: .isMe, consentNote: "", method: .photos, modelAt: model))
        let me = try lib.add(name: "Zach", heightM: 1.78, consent: .isMe, consentNote: "", method: .photos, modelAt: model)
        let friend = try lib.add(name: "Kai", heightM: 1.83, consent: .writtenConsent, consentNote: "Signed release from Kai, 7 Dec 2026", method: .video, modelAt: model)
        XCTAssertEqual(lib.all().map(\.name), ["Zach", "Kai"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: lib.folder(for: me.id).appendingPathComponent("clone-texture.png").path), "texture travels with the model")
        var r = WorldDirector.plan(prompt: "Two warriors fight on a snowy mountain at sunset")
        lib.cast(into: &r, assignments: [0: me.id, 1: friend.id, 5: me.id], relativeTo: docs)
        XCTAssertEqual(r.characters[0].scanFile, "Clones/\(me.id)/clone.usdz")
        XCTAssertEqual(r.characters[1].name, "Kai"); XCTAssertEqual(r.characters[1].heightM, 1.83)
        try lib.addPhoto(me, data: Data([7]), name: "portrait-1.jpg")
        try lib.addPhoto(me, data: Data([8]), name: "front.jpg")
        XCTAssertEqual(lib.photos(me).map(\.lastPathComponent), ["portrait-1.jpg", "front.jpg"], "portraits first, textures excluded")
        try lib.remove(me.id)
        XCTAssertEqual(lib.all().map(\.name), ["Kai"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: lib.folder(for: me.id).path))
    }
}
