#if canImport(SceneKit)
import SceneKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import Metal
import QuartzCore
import CoreGraphics
import Foundation
import JarvisCore

/// Builds and animates a SceneKit scene from a J.A.R.V.I.S. WorldRecipe: terrain, sky light, fog, water, props,
/// full-body characters, particle VFX and cinematic camera coverage. Stylised 3D (game-engine quality), not photoreal.
public final class WorldScene {
    public let recipe: WorldRecipe
    public let scene = SCNScene()
    public let cameraNode = SCNNode()
    let chor: Choreographer
    var rigs: [(root: SCNNode, hips: SCNNode, joints: [Joint: SCNNode], legLength: Double)] = []
    var timed: [(node: SCNNode, start: Double, end: Double, kind: WorldRecipe.VFXKind)] = []
    var sun = SCNNode()
    var lightningLight = SCNNode()
    var spinners: [SCNNode] = []
    /// Captured performances by character index (owner acts it out; the digital actor performs it).
    public var mocap: [Int: MocapClip] = [:]
    /// Digital-double scans used for characters (by index), and any scan that failed (the primitive actor is used instead).
    public private(set) var scanReports: [Int: ScannedActor.Report] = [:]
    public private(set) var scanErrors: [Int: String] = [:]

    /// Resolves a scan path: absolute paths as-is, relative paths against the app's Documents folder (container paths
    /// change between app updates, so the app stores relative paths).
    public static func resolveScan(_ path: String) -> URL {
        if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return docs.appendingPathComponent(path)
    }

    public init(recipe: WorldRecipe) {
        self.recipe = recipe
        chor = Choreographer(recipe: recipe)
        buildSky(); buildTerrain(); buildWater(); buildProps(); buildCharacters(); buildEffects(); buildCamera()
        update(time: 0)
    }

    // MARK: helpers
    #if canImport(UIKit)
    typealias PlatformColor = UIColor
    #else
    typealias PlatformColor = NSColor
    #endif
    static func pcolor(_ hex: UInt32, _ a: CGFloat = 1) -> PlatformColor {
        PlatformColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
    }
    static func color(_ c: RGB, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: a) }
    static func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
    }
    static func material(_ c: CGColor, rough: CGFloat = 0.8, metal: CGFloat = 0, emission: CGColor? = nil) -> SCNMaterial {
        let m = SCNMaterial(); m.lightingModel = .physicallyBased
        m.diffuse.contents = c; m.roughness.contents = rough; m.metalness.contents = metal
        if let e = emission { m.emission.contents = e }
        return m
    }
    static func node(_ g: SCNGeometry, _ m: SCNMaterial, at p: SCNVector3 = SCNVector3(0, 0, 0)) -> SCNNode { g.materials = [m]; let n = SCNNode(geometry: g); n.position = p; return n }
    #if canImport(UIKit)
    typealias SF = Float
    #else
    typealias SF = CGFloat
    #endif
    static func f(_ d: Double) -> CGFloat { CGFloat(d) }
    static func v(_ x: Double, _ y: Double, _ z: Double) -> SCNVector3 { SCNVector3(SF(x), SF(y), SF(z)) }

    static let softDot: CGImage = {
        var img = RGBAImage(width: 64, height: 64, fill: (0, 0, 0, 0))
        for y in 0..<64 { for x in 0..<64 {
            let d = hypot(Double(x) - 31.5, Double(y) - 31.5) / 32, a = Float(max(0, 1 - d * d))
            let i = img.index(x, y); img.pixels[i] = 1; img.pixels[i + 1] = 1; img.pixels[i + 2] = 1; img.pixels[i + 3] = a * a
        } }
        return ImageBridge.cgImageWithAlpha(img)
    }()

    // MARK: sky, light, fog
    var skyColors: (top: UInt32, horizon: UInt32, sun: UInt32, sunIntensity: CGFloat, ambient: CGFloat, elevation: Double) {
        switch recipe.time {
        case .dawn: return (0x3B5B8F, 0xF2B38A, 0xFFC79A, 900, 250, 0.12)
        case .day: return (0x2F6FC4, 0xBFD9F2, 0xFFF4E2, 1600, 450, 0.9)
        case .sunset: return (0x2A2F66, 0xF08A4B, 0xFF9C5A, 1100, 260, 0.08)
        case .night: return (0x050A1A, 0x16203D, 0x9DB4FF, 160, 60, 0.7)
        }
    }

    func buildSky() {
        var s = skyColors
        if recipe.weather == .storm || recipe.weather == .rain || recipe.weather == .fog { s.top = 0x4A5361; s.horizon = 0x8E979F; s.sunIntensity *= 0.45 }
        if recipe.terrain == .alien { s.top = 0x2B0F4A; s.horizon = 0xD9677B }
        var sky = RGBAImage(width: 512, height: 256)
        let top = RGB(hex: s.top), hor = RGB(hex: s.horizon)
        for y in 0..<256 {
            let u = Float(y) / 255, c = u < 0.5 ? top.mix(hor, pow(u / 0.5, 1.6)) : hor.scaled(1 - (u - 0.5) * 0.5)
            for x in 0..<512 { let i = sky.index(x, y); sky.pixels[i] = c.r; sky.pixels[i + 1] = c.g; sky.pixels[i + 2] = c.b }
        }
        if recipe.time == .night && recipe.weather == .clear {
            var rng = SplitMix64(seed: recipe.seed &+ 5)
            for _ in 0..<500 { let x = rng.int(0...511), y = rng.int(0...110), b = Float(0.5 + rng.unit() * 0.5); let i = sky.index(x, y); sky.pixels[i] = b; sky.pixels[i + 1] = b; sky.pixels[i + 2] = b }
        }
        let cg = ImageBridge.cgImage(sky)
        scene.background.contents = cg
        scene.lightingEnvironment.contents = cg
        scene.lightingEnvironment.intensity = recipe.time == .night ? 0.25 : 1.0
        let light = SCNLight(); light.type = .directional; light.color = Self.color(s.sun); light.intensity = s.sunIntensity
        light.castsShadow = true; light.shadowMode = .deferred; light.shadowSampleCount = 8; light.shadowRadius = 3
        light.shadowMapSize = CGSize(width: 2048, height: 2048); light.orthographicScale = 40; light.automaticallyAdjustsShadowProjection = true
        light.shadowColor = Self.color(0x000000, 0.6)
        sun.light = light
        sun.eulerAngles = SCNVector3(SF(-max(0.15, s.elevation)), 0.6, 0)
        scene.rootNode.addChildNode(sun)
        let amb = SCNNode(); amb.light = SCNLight(); amb.light!.type = .ambient; amb.light!.intensity = s.ambient; amb.light!.color = Self.color(s.horizon)
        scene.rootNode.addChildNode(amb)
        lightningLight.light = SCNLight(); lightningLight.light!.type = .directional; lightningLight.light!.intensity = 0; lightningLight.light!.color = Self.color(0xDDE6FF)
        lightningLight.eulerAngles = SCNVector3(-1.2, -0.4, 0); scene.rootNode.addChildNode(lightningLight)
        let fogDist: CGFloat = recipe.weather == .fog ? 35 : (recipe.weather == .clear ? 160 : 80)
        scene.fogStartDistance = fogDist * 0.25; scene.fogEndDistance = fogDist; scene.fogColor = Self.color(s.horizon); scene.fogDensityExponent = 1.4
    }

    // MARK: terrain
    func groundColor(_ h: Double, _ slope: Double, _ rng: inout SplitMix64) -> RGB {
        let j = Float(rng.unit() * 0.06 - 0.03)
        let base: RGB
        switch recipe.terrain {
        case .snowfield: base = slope > 0.6 ? RGB(0.5, 0.5, 0.55) : RGB(0.92, 0.94, 0.98)
        case .desert: base = RGB(0.82, 0.66, 0.45)
        case .beach: base = h < 0.4 ? RGB(0.86, 0.78, 0.6) : RGB(0.45, 0.55, 0.3)
        case .city, .interior: base = recipe.terrain == .interior ? RGB(0.42, 0.3, 0.22) : RGB(0.22, 0.22, 0.24)
        case .alien: base = RGB(0.45, 0.25, 0.5).mix(RGB(0.2, 0.6, 0.6), Float(min(1, max(0, h / 15))))
        case .mountains: base = slope > 0.7 ? RGB(0.42, 0.4, 0.38) : (h > 22 ? RGB(0.93, 0.94, 0.97) : RGB(0.3, 0.42, 0.22))
        default: base = slope > 0.8 ? RGB(0.4, 0.36, 0.3) : RGB(0.28, 0.45, 0.2)
        }
        let snowy = (recipe.weather == .snow || recipe.terrain == .snowfield) && recipe.terrain != .interior && recipe.terrain != .city ? Float(slope > 0.75 ? 0.4 : 0.9) : 0
        return RGB(base.r + j, base.g + j, base.b + j).mix(RGB(0.93, 0.94, 0.97), snowy)
    }

    func buildTerrain() {
        let n = 140, span = 280.0, step = span / Double(n)
        let field = chor.terrain
        var verts: [SCNVector3] = [], norms: [SCNVector3] = [], cols: [Float] = [], idx: [Int32] = []
        var rng = SplitMix64(seed: recipe.seed)
        for zi in 0...n { for xi in 0...n {
            let x = -span / 2 + Double(xi) * step, z = -span / 2 + Double(zi) * step
            let h = field.height(x, z)
            let dx = field.height(x + 0.5, z) - field.height(x - 0.5, z), dz = field.height(x, z + 0.5) - field.height(x, z - 0.5)
            let nx = -dx, ny = 1.0, nz = -dz, l = sqrt(nx * nx + ny * ny + nz * nz)
            verts.append(Self.v(x, h, z)); norms.append(Self.v(nx / l, ny / l, nz / l))
            let c = groundColor(h, 1 - ny / l, &rng); cols += [c.r, c.g, c.b, 1]
        } }
        for zi in 0..<n { for xi in 0..<n {
            let a = Int32(zi * (n + 1) + xi), b = a + 1, c = a + Int32(n + 1), d = c + 1
            idx += [a, c, b, b, c, d]
        } }
        let colorData = cols.withUnsafeBufferPointer { Data(buffer: $0) }
        let colorSrc = SCNGeometrySource(data: colorData, semantic: .color, vectorCount: verts.count, usesFloatComponents: true, componentsPerVector: 4,
                                         bytesPerComponent: 4, dataOffset: 0, dataStride: 16)
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: norms), colorSrc], elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        let m = SCNMaterial(); m.lightingModel = .physicallyBased; m.diffuse.contents = Self.color(0xFFFFFF); m.roughness.contents = 0.95
        g.materials = [m]
        let t = SCNNode(geometry: g); t.castsShadow = false
        scene.rootNode.addChildNode(t)
    }

    func buildWater() {
        guard recipe.water || recipe.terrain == .beach else { return }
        let p = SCNPlane(width: 600, height: 600)
        let m = Self.material(Self.color(recipe.time == .night ? 0x0A1830 : 0x1E5A7A, 0.85), rough: 0.08, metal: 0.2)
        m.transparency = 0.85
        let n = Self.node(p, m, at: Self.v(0, recipe.terrain == .beach ? -0.4 : -1.2, recipe.terrain == .beach ? -40 : 0))
        n.eulerAngles = SCNVector3(-SF.pi / 2, 0, 0)
        scene.rootNode.addChildNode(n)
    }

    // MARK: props
    func makeProp(_ k: WorldRecipe.PropKind, _ rng: inout SplitMix64) -> SCNNode {
        let n = SCNNode()
        let s = 0.75 + rng.unit() * 0.6
        switch k {
        case .tree:
            n.addChildNode(Self.node(SCNCylinder(radius: 0.22 * s, height: 3 * s), Self.material(Self.color(0x5B3A22)), at: Self.v(0, 1.5 * s, 0)))
            let leaf = Self.material(Self.color(rng.pick([0x2F6B2A, 0x3D7D31, 0x4F8A2B, 0x2B5E3A])), rough: 0.9)
            for _ in 0..<3 { n.addChildNode(Self.node(SCNSphere(radius: (1.3 + rng.unit() * 0.6) * s), leaf, at: Self.v((rng.unit() - 0.5) * 1.4 * s, (3.4 + rng.unit()) * s, (rng.unit() - 0.5) * 1.4 * s))) }
        case .pine:
            n.addChildNode(Self.node(SCNCylinder(radius: 0.18 * s, height: 2 * s), Self.material(Self.color(0x4A2F1C)), at: Self.v(0, 1 * s, 0)))
            let leaf = Self.material(Self.color(recipe.weather == .snow || recipe.terrain == .snowfield ? 0x4E7A66 : 0x1F4D2E), rough: 0.9)
            for i in 0..<3 { n.addChildNode(Self.node(SCNCone(topRadius: 0, bottomRadius: (1.8 - Double(i) * 0.45) * s, height: 2.4 * s), leaf, at: Self.v(0, (2.4 + Double(i) * 1.4) * s, 0))) }
        case .rock:
            let r = Self.node(SCNSphere(radius: 0.8 * s), Self.material(Self.color(rng.pick([0x6E6A64, 0x7B746A, 0x5D5A57])), rough: 0.95))
            (r.geometry as? SCNSphere)?.segmentCount = 9
            r.scale = Self.v(1 + rng.unit(), 0.5 + rng.unit() * 0.5, 1 + rng.unit()); r.eulerAngles.y = SF(rng.unit() * 6)
            n.addChildNode(r)
        case .building:
            let w = 6 + rng.unit() * 8, h = 10 + rng.unit() * 45, d = 6 + rng.unit() * 8
            let m = Self.material(Self.color(rng.pick([0x3A3F47, 0x58524B, 0x2E3440, 0x6B6E73])), rough: 0.6, metal: 0.1)
            if recipe.time == .night || recipe.time == .sunset { m.emission.contents = WorldScene.windowTexture; m.emission.intensity = 0.9 }
            else { m.diffuse.contents = WorldScene.windowTexture; m.multiply.contents = Self.color(rng.pick([0x9AA2AD, 0xB0A898, 0x8C96A8])) }
            m.diffuse.wrapS = .repeat; m.diffuse.wrapT = .repeat; m.emission.wrapS = .repeat; m.emission.wrapT = .repeat
            let scale = SCNMatrix4MakeScale(SF(w / 3), SF(h / 3), 1)
            m.diffuse.contentsTransform = scale; m.emission.contentsTransform = scale
            n.addChildNode(Self.node(SCNBox(width: Self.f(w), height: Self.f(h), length: Self.f(d), chamferRadius: 0.1), m, at: Self.v(0, h / 2, 0)))
        case .tower:
            n.addChildNode(Self.node(SCNCylinder(radius: 2.2, height: 18), Self.material(Self.color(0x8A8178)), at: Self.v(0, 9, 0)))
            n.addChildNode(Self.node(SCNCone(topRadius: 0, bottomRadius: 2.8, height: 5), Self.material(Self.color(0x6B2E2E)), at: Self.v(0, 20.5, 0)))
        case .house:
            n.addChildNode(Self.node(SCNBox(width: 6, height: 3.5, length: 5, chamferRadius: 0.05), Self.material(Self.color(rng.pick([0xC9B79C, 0x9E6B4A, 0xE0D6C2]))), at: Self.v(0, 1.75, 0)))
            let roof = Self.node(SCNPyramid(width: 7, height: 2.6, length: 6), Self.material(Self.color(0x5A2A22)), at: Self.v(0, 3.5, 0)); n.addChildNode(roof)
            let win = Self.material(Self.color(0x222222), emission: recipe.time == .night || recipe.time == .sunset ? Self.color(0xFFC66B) : nil)
            n.addChildNode(Self.node(SCNBox(width: 1.2, height: 1, length: 0.05, chamferRadius: 0), win, at: Self.v(1.4, 2, 2.52)))
        case .lamp:
            n.addChildNode(Self.node(SCNCylinder(radius: 0.06, height: 4), Self.material(Self.color(0x222428), rough: 0.4, metal: 0.8), at: Self.v(0, 2, 0)))
            let bulb = Self.node(SCNSphere(radius: 0.22), Self.material(Self.color(0xFFFFFF), emission: Self.color(0xFFD9A0)), at: Self.v(0, 4.1, 0))
            n.addChildNode(bulb)
        case .car:
            let paint = Self.material(Self.color(rng.pick([0xA11D21, 0x1E3A8A, 0xE5E7EB, 0x111827])), rough: 0.25, metal: 0.6)
            n.addChildNode(Self.node(SCNBox(width: 1.9, height: 0.7, length: 4.3, chamferRadius: 0.25), paint, at: Self.v(0, 0.65, 0)))
            n.addChildNode(Self.node(SCNBox(width: 1.7, height: 0.6, length: 2.2, chamferRadius: 0.25), Self.material(Self.color(0x1B2330), rough: 0.1, metal: 0.3), at: Self.v(0, 1.25, -0.2)))
            for (x, z) in [(-0.95, 1.4), (0.95, 1.4), (-0.95, -1.4), (0.95, -1.4)] {
                let w = Self.node(SCNCylinder(radius: 0.36, height: 0.25), Self.material(Self.color(0x0B0B0B)), at: Self.v(x, 0.36, z)); w.eulerAngles.z = .pi / 2; n.addChildNode(w)
            }
        case .crystal:
            let c = Self.material(Self.color(rng.pick([0x5EEAD4, 0xC084FC, 0x60A5FA]), 0.8), rough: 0.1, metal: 0.1, emission: Self.color(rng.pick([0x2DD4BF, 0xA855F7, 0x3B82F6])))
            let h = 2 + rng.unit() * 5
            let p = Self.node(SCNPyramid(width: Self.f(h * 0.35), height: Self.f(h), length: Self.f(h * 0.35)), c); p.eulerAngles = Self.v((rng.unit() - 0.5) * 0.5, rng.unit() * 6, (rng.unit() - 0.5) * 0.5)
            n.addChildNode(p)
        case .campfire:
            for k in 0..<8 { let a = Double(k) / 8 * 2 * .pi; n.addChildNode(Self.node(SCNSphere(radius: 0.18), Self.material(Self.color(0x6B6B6B)), at: Self.v(cos(a) * 0.7, 0.1, sin(a) * 0.7))) }
            for k in 0..<3 { let l = Self.node(SCNCylinder(radius: 0.08, height: 1.1), Self.material(Self.color(0x3B2414)), at: Self.v(0, 0.25, 0)); l.eulerAngles = Self.v(1.2, Double(k) * 2.1, 0); n.addChildNode(l) }
        case .bench:
            n.addChildNode(Self.node(SCNBox(width: 1.8, height: 0.08, length: 0.5, chamferRadius: 0.02), Self.material(Self.color(0x7A5230)), at: Self.v(0, 0.48, 0)))
            for x in [-0.8, 0.8] { n.addChildNode(Self.node(SCNBox(width: 0.08, height: 0.48, length: 0.45, chamferRadius: 0), Self.material(Self.color(0x2A2A2A)), at: Self.v(x, 0.24, 0))) }
        case .table:
            n.addChildNode(Self.node(SCNBox(width: 1.6, height: 0.06, length: 0.9, chamferRadius: 0.02), Self.material(Self.color(0x6B4A2E), rough: 0.5), at: Self.v(0, 0.75, 0)))
            for (x, z) in [(-0.7, -0.38), (0.7, -0.38), (-0.7, 0.38), (0.7, 0.38)] { n.addChildNode(Self.node(SCNCylinder(radius: 0.04, height: 0.75), Self.material(Self.color(0x4A3220)), at: Self.v(x, 0.375, z))) }
        case .wall:
            n.addChildNode(Self.node(SCNBox(width: 18, height: 4, length: 0.3, chamferRadius: 0), Self.material(Self.color(rng.pick([0xD8CFC4, 0xA8B5A2, 0xC2B8A3]))), at: Self.v(0, 2, 0)))
        case .ruin:
            for k in 0..<5 {
                let h = 1 + rng.unit() * 5
                n.addChildNode(Self.node(SCNCylinder(radius: 0.5, height: Self.f(h)), Self.material(Self.color(0xBFB6A2)), at: Self.v(Double(k) * 2.5 - 5, h / 2, 0)))
            }
        case .ship:
            let hull = Self.material(Self.color(0xC9CED6), rough: 0.25, metal: 0.85)
            let body = Self.node(SCNCapsule(capRadius: 2.2, height: 18), hull, at: Self.v(0, 7, 0)); body.eulerAngles.x = .pi / 2; n.addChildNode(body)
            n.addChildNode(Self.node(SCNBox(width: 16, height: 0.4, length: 5, chamferRadius: 0.2), hull, at: Self.v(0, 7, 2)))
            n.addChildNode(Self.node(SCNSphere(radius: 0.9), Self.material(Self.color(0x60A5FA), emission: Self.color(0x60A5FA)), at: Self.v(0, 7, 9.6)))
            n.position.y = 2
        }
        return n
    }

    static let windowTexture: CGImage = {
        var img = RGBAImage(width: 64, height: 64, fill: (0.08, 0.09, 0.11, 1))
        var rng = SplitMix64(seed: 77)
        for gy in 0..<8 { for gx in 0..<6 {
            let lit = rng.chance(0.55)
            for y in (gy * 8 + 2)..<(gy * 8 + 6) { for x in (gx * 10 + 3)..<(gx * 10 + 9) where x < 64 {
                let i = img.index(x, y); img.pixels[i] = lit ? 1 : 0.15; img.pixels[i + 1] = lit ? 0.84 : 0.2; img.pixels[i + 2] = lit ? 0.55 : 0.28
            } }
        } }
        return ImageBridge.cgImage(img)
    }()

    /// Tall scenery keeps further from the action than small dressing.
    static func clearRadius(_ k: WorldRecipe.PropKind) -> Double {
        switch k {
        case .building, .tower, .house, .ship, .ruin: return 14
        case .tree, .pine: return 8
        case .crystal, .rock, .car: return 4.5
        default: return 2.5
        }
    }

    func buildProps() {
        var rng = SplitMix64(seed: recipe.seed &+ 99)
        var lamps = 0
        for p in recipe.props {
            for k in 0..<p.count {
                var x: Double, z: Double, tries = 0
                repeat {
                    let a = rng.unit() * 2 * .pi, r = p.radius < 1 ? 0 : (p.kind == .wall ? p.radius : 9 + rng.unit() * max(1, p.radius - 9))
                    x = p.center.x + (p.kind == .wall ? [0, p.radius, 0, -p.radius][k % 4] : cos(a) * r)
                    z = p.center.z + (p.kind == .wall ? [-p.radius, 0, p.radius, 0][k % 4] : sin(a) * r)
                    tries += 1
                } while tries < 12 && p.kind != .wall && p.radius >= 1 && chor.clearance(x, z) < Self.clearRadius(p.kind)
                if p.kind != .wall && p.radius >= 1 && chor.clearance(x, z) < Self.clearRadius(p.kind) { continue }
                let n = makeProp(p.kind, &rng)
                n.position = Self.v(x, chor.terrain.height(x, z), z)
                if p.kind == .wall { n.eulerAngles.y = k % 2 == 1 ? .pi / 2 : 0 } else { n.eulerAngles.y += SF(rng.unit() * 6.28) }
                if p.kind == .lamp && lamps < 6 && (recipe.time == .night || recipe.time == .sunset || recipe.terrain == .interior) {
                    let l = SCNNode(); l.light = SCNLight(); l.light!.type = .omni; l.light!.color = Self.color(0xFFC98A); l.light!.intensity = 900
                    l.light!.attenuationEndDistance = 14; l.position = Self.v(0, 3.9, 0); n.addChildNode(l); lamps += 1
                }
                scene.rootNode.addChildNode(n)
            }
        }
    }

    // MARK: characters
    func buildCharacters() {
        for (ci, c) in recipe.characters.enumerated() {
            if let path = c.scanFile {
                do {
                    let actor = try ScannedActor.load(Self.resolveScan(path), heightM: c.heightM)
                    let rig = actor.makeRig()
                    scene.rootNode.addChildNode(rig.root)
                    rigs.append(rig); scanReports[ci] = actor.report
                    continue
                } catch { scanErrors[ci] = error.localizedDescription }
            }
            let H = c.heightM, ap = c.appearance
            let skin = Self.material(Self.color(ap.skin), rough: 0.55)
            let top = Self.material(Self.color(ap.top), rough: 0.75), bottom = Self.material(Self.color(ap.bottom), rough: 0.8)
            let hair = Self.material(Self.color(ap.hair), rough: 0.6), shoe = Self.material(Self.color(0x1A1A1A), rough: 0.5)
            let accent = ap.accent.map { Self.material(Self.color($0)) }
            let root = SCNNode(), hips = SCNNode()
            var j: [Joint: SCNNode] = [.hips: hips]
            let legL = 0.47 * H, upperLeg = 0.245 * H, lowerLeg = 0.225 * H, torso = 0.3 * H, upperArm = 0.17 * H, lowerArm = 0.15 * H
            let b = ap.build
            hips.position = Self.v(0, legL, 0); root.addChildNode(hips)
            func limb(_ parent: SCNNode, _ name: Joint, at: SCNVector3, length: Double, radius: Double, mat: SCNMaterial, down: Bool = true) -> SCNNode {
                let jn = SCNNode(); jn.position = at; parent.addChildNode(jn); j[name] = jn
                let g = Self.node(SCNCapsule(capRadius: Self.f(radius), height: Self.f(length + radius)), mat, at: Self.v(0, down ? -length / 2 : length / 2, 0))
                jn.addChildNode(g); return jn
            }
            // Pelvis + torso
            hips.addChildNode(Self.node(SCNCapsule(capRadius: Self.f(0.075 * H * b), height: Self.f(0.2 * H * b)), bottom, at: Self.v(0, 0.02 * H, 0)))
            (hips.childNodes.last!).eulerAngles.z = .pi / 2
            let spine = SCNNode(); spine.position = Self.v(0, 0.04 * H, 0); hips.addChildNode(spine); j[.spine] = spine
            let chest = SCNNode(); chest.position = Self.v(0, 0.12 * H, 0); spine.addChildNode(chest); j[.chest] = chest
            let torsoNode = Self.node(SCNCapsule(capRadius: Self.f(0.1 * H * b), height: Self.f(torso)), top, at: Self.v(0, 0.02 * H, 0)); torsoNode.scale = Self.v(1.05, 1, 0.62)
            chest.addChildNode(torsoNode)
            if let accent { chest.addChildNode(Self.node(SCNTorus(ringRadius: Self.f(0.07 * H), pipeRadius: Self.f(0.018 * H)), accent, at: Self.v(0, 0.16 * H, 0))) }
            let neck = limb(chest, .neck, at: Self.v(0, 0.165 * H, 0), length: 0.05 * H, radius: 0.03 * H, mat: skin, down: false)
            let head = SCNNode(); head.position = Self.v(0, 0.05 * H, 0); neck.addChildNode(head); j[.head] = head
            let skull = Self.node(SCNSphere(radius: Self.f(0.062 * H)), skin, at: Self.v(0, 0.06 * H, 0)); skull.scale = Self.v(0.9, 1.08, 0.95); head.addChildNode(skull)
            let hairCap = Self.node(SCNSphere(radius: Self.f(0.066 * H)), hair, at: Self.v(0, 0.075 * H, -0.008 * H)); hairCap.scale = Self.v(0.95, ap.hairStyle == .buzz ? 0.9 : 1.02, 1)
            head.addChildNode(hairCap)
            if ap.hairStyle == .long || ap.hairStyle == .curly {
                let back = Self.node(SCNCapsule(capRadius: Self.f(0.055 * H), height: Self.f(0.2 * H)), hair, at: Self.v(0, 0.01 * H, -0.035 * H)); back.scale = Self.v(1.1, 1, 0.6); head.addChildNode(back)
            }
            if ap.hairStyle == .bun { head.addChildNode(Self.node(SCNSphere(radius: Self.f(0.03 * H)), hair, at: Self.v(0, 0.13 * H, -0.04 * H))) }
            let eye = Self.material(Self.color(0x111111), rough: 0.2)
            for x in [-0.022, 0.022] { head.addChildNode(Self.node(SCNSphere(radius: Self.f(0.008 * H)), eye, at: Self.v(x * H, 0.068 * H, 0.052 * H))) }
            head.addChildNode(Self.node(SCNSphere(radius: Self.f(0.012 * H)), skin, at: Self.v(0, 0.052 * H, 0.06 * H)))   // nose
            // Arms
            for (side, sh, el) in [(1.0, Joint.lShoulder, Joint.lElbow), (-1.0, Joint.rShoulder, Joint.rElbow)] {
                let s = limb(chest, sh, at: Self.v(side * 0.12 * H * b, 0.15 * H, 0), length: upperArm, radius: 0.034 * H * b, mat: top)
                let e = limb(s, el, at: Self.v(0, -upperArm, 0), length: lowerArm, radius: 0.028 * H, mat: skin)
                e.addChildNode(Self.node(SCNSphere(radius: Self.f(0.035 * H)), skin, at: Self.v(0, -lowerArm - 0.03 * H, 0)))
            }
            // Legs
            for (side, hp, kn, an) in [(1.0, Joint.lHip, Joint.lKnee, Joint.lAnkle), (-1.0, Joint.rHip, Joint.rKnee, Joint.rAnkle)] {
                let h = limb(hips, hp, at: Self.v(side * 0.055 * H * b, 0, 0), length: upperLeg, radius: 0.05 * H * b, mat: bottom)
                let k = limb(h, kn, at: Self.v(0, -upperLeg, 0), length: lowerLeg, radius: 0.04 * H, mat: bottom)
                let a = SCNNode(); a.position = Self.v(0, -lowerLeg, 0); k.addChildNode(a); j[an] = a
                a.addChildNode(Self.node(SCNBox(width: Self.f(0.06 * H), height: Self.f(0.04 * H), length: Self.f(0.15 * H), chamferRadius: Self.f(0.015 * H)), shoe, at: Self.v(0, -0.01 * H, 0.035 * H)))
            }
            scene.rootNode.addChildNode(root)
            rigs.append((root, hips, j, legL))
        }
    }

    func apply(_ p: BodyPose3D, to r: (root: SCNNode, hips: SCNNode, joints: [Joint: SCNNode], legLength: Double)) {
        r.root.position = Self.v(p.x, p.y, p.z)
        r.root.eulerAngles = SCNVector3(0, SF(p.heading), 0)
        r.hips.position = Self.v(0, r.legLength + p.hipsLift, 0)
        for (joint, node) in r.joints {
            let a = p.angle(joint)
            switch joint {
            case .hips, .spine, .chest, .neck, .head: node.eulerAngles = Self.v(a.pitch, a.yaw, a.roll)
            case .lShoulder: node.eulerAngles = Self.v(-a.pitch, a.yaw, a.roll)
            case .rShoulder: node.eulerAngles = Self.v(-a.pitch, -a.yaw, -a.roll)
            case .lElbow, .rElbow: node.eulerAngles = Self.v(-a.bend, 0, 0)
            case .lHip: node.eulerAngles = Self.v(-a.pitch, a.yaw, a.roll)
            case .rHip: node.eulerAngles = Self.v(-a.pitch, -a.yaw, -a.roll)
            case .lKnee, .rKnee: node.eulerAngles = Self.v(a.bend, 0, 0)
            case .lAnkle, .rAnkle: node.eulerAngles = Self.v(-a.pitch, 0, 0)
            }
        }
    }

    // MARK: effects
    func particles(_ k: WorldRecipe.VFXKind, intensity I: Double) -> SCNParticleSystem {
        let p = SCNParticleSystem()
        p.particleImage = WorldScene.softDot
        p.isAffectedByGravity = false
        p.blendMode = .additive
        switch k {
        case .fire:
            p.birthRate = 260 * I; p.particleLifeSpan = 0.9; p.particleLifeSpanVariation = 0.3; p.emitterShape = SCNSphere(radius: 0.35)
            p.particleVelocity = 1.2; p.particleVelocityVariation = 0.6; p.acceleration = Self.v(0, 2.2, 0); p.particleSize = 0.45; p.particleSizeVariation = 0.2
            p.particleColor = Self.pcolor(0xFF7A1A); p.particleColorVariation = SCNVector4(0.06, 0.2, 0.2, 0)
            p.propertyControllers = [.size: Self.ramp([1, 0.2]), .opacity: Self.ramp([0, 1, 0])]
        case .smoke:
            p.blendMode = .alpha; p.birthRate = 40 * I; p.particleLifeSpan = 5; p.emitterShape = SCNSphere(radius: 0.5); p.particleVelocity = 0.8
            p.acceleration = Self.v(0.3, 0.9, 0); p.particleSize = 1.2; p.particleColor = Self.pcolor(0x545454, 0.35)
            p.propertyControllers = [.size: Self.ramp([0.6, 2.6]), .opacity: Self.ramp([0, 0.5, 0])]
        case .rain:
            p.blendMode = .alpha; p.birthRate = 6000 * I; p.particleLifeSpan = 1.4; p.emitterShape = SCNBox(width: 40, height: 0.1, length: 40, chamferRadius: 0)
            p.emittingDirection = Self.v(0, -1, 0); p.particleVelocity = 16; p.particleSize = 0.018; p.stretchFactor = 0.06; p.particleColor = Self.pcolor(0xC9D6E3, 0.45)
        case .snow:
            p.blendMode = .alpha; p.birthRate = 1500 * I; p.particleLifeSpan = 9; p.emitterShape = SCNBox(width: 40, height: 0.1, length: 40, chamferRadius: 0)
            p.emittingDirection = Self.v(0, -1, 0); p.particleVelocity = 1.3; p.particleVelocityVariation = 0.6; p.particleSize = 0.09; p.particleColor = Self.pcolor(0xFFFFFF, 0.95)
            p.acceleration = Self.v(0.3, 0, 0)
        case .sparks:
            p.isAffectedByGravity = true; p.birthRate = 160 * I; p.particleLifeSpan = 0.7; p.emitterShape = SCNSphere(radius: 0.1); p.spreadingAngle = 70
            p.emittingDirection = Self.v(0, 1, 0); p.particleVelocity = 4.5; p.particleVelocityVariation = 2; p.particleSize = 0.035; p.stretchFactor = 0.03
            p.particleColor = Self.pcolor(0xFFD27A)
        case .magic:
            p.birthRate = 220 * I; p.particleLifeSpan = 2; p.emitterShape = SCNTorus(ringRadius: 1, pipeRadius: 0.1); p.particleVelocity = 0.4; p.acceleration = Self.v(0, 0.6, 0)
            p.particleSize = 0.09; p.particleColor = Self.pcolor(0xB794F4); p.particleColorVariation = SCNVector4(0.25, 0.3, 0, 0); p.particleAngularVelocity = 180
            p.propertyControllers = [.opacity: Self.ramp([0, 1, 0])]
        case .explosion:
            p.birthRate = 9000 * I; p.emissionDuration = 0.12; p.loops = false; p.particleLifeSpan = 1.3; p.particleLifeSpanVariation = 0.5
            p.emitterShape = SCNSphere(radius: 0.6); p.spreadingAngle = 180; p.particleVelocity = 9; p.particleVelocityVariation = 5; p.particleSize = 0.6
            p.particleColor = Self.pcolor(0xFF8A2A); p.particleColorVariation = SCNVector4(0.05, 0.3, 0.3, 0); p.dampingFactor = 2.5
            p.propertyControllers = [.size: Self.ramp([0.6, 2.2]), .opacity: Self.ramp([1, 0.6, 0])]
        case .fireflies:
            p.birthRate = 25 * I; p.particleLifeSpan = 6; p.emitterShape = SCNBox(width: 24, height: 3, length: 24, chamferRadius: 0); p.particleVelocity = 0.25
            p.particleVelocityVariation = 0.25; p.particleSize = 0.05; p.particleColor = Self.pcolor(0xD9F99D); p.propertyControllers = [.opacity: Self.ramp([0, 1, 0.2, 1, 0])]
        case .dust:
            p.blendMode = .alpha; p.birthRate = 60 * I; p.particleLifeSpan = 6; p.emitterShape = SCNBox(width: 30, height: 2, length: 30, chamferRadius: 0)
            p.particleVelocity = 0.5; p.acceleration = Self.v(1.4, 0.1, 0); p.particleSize = 0.9; p.particleColor = Self.pcolor(0xC2A27A, 0.18)
        case .portal:
            p.birthRate = 400 * I; p.particleLifeSpan = 1.4; p.emitterShape = SCNTorus(ringRadius: 2.4, pipeRadius: 0.15); p.particleVelocity = 0.3
            p.particleSize = 0.08; p.particleColor = Self.pcolor(0x67E8F9); p.particleColorVariation = SCNVector4(0.15, 0.2, 0, 0)
            p.propertyControllers = [.opacity: Self.ramp([0, 1, 0])]
        case .lightning, .energyBeam:
            p.birthRate = 0
        }
        return p
    }

    static func ramp(_ values: [Double]) -> SCNParticlePropertyController {
        let a = CAKeyframeAnimation(); a.values = values.map { NSNumber(value: $0) }; a.duration = 1
        return SCNParticlePropertyController(animation: a)
    }

    func buildEffects() {
        for e in recipe.effects {
            let holder = SCNNode()
            let y = chor.terrain.height(e.at.x, e.at.z)
            holder.position = Self.v(e.at.x, y, e.at.z)
            switch e.kind {
            case .rain, .snow:
                holder.position = Self.v(0, 12, 0); holder.addParticleSystem(particles(e.kind, intensity: e.intensity))
                cameraNode.addChildNode(holder); timed.append((holder, e.start, e.end, e.kind)); continue
            case .fire:
                holder.addParticleSystem(particles(.fire, intensity: e.intensity)); holder.addParticleSystem(particles(.sparks, intensity: 0.3))
                let s = SCNNode(); s.position = Self.v(0, 1.2, 0); s.addParticleSystem(particles(.smoke, intensity: 0.6)); holder.addChildNode(s)
                let l = SCNNode(); l.light = SCNLight(); l.light!.type = .omni; l.light!.color = Self.color(0xFF8A3D); l.light!.intensity = 1400 * e.intensity
                l.light!.attenuationEndDistance = 12; l.position = Self.v(0, 1, 0); l.name = "flicker"; holder.addChildNode(l)
            case .portal:
                holder.position.y += 2.6
                let ring = Self.node(SCNTorus(ringRadius: 2.4, pipeRadius: 0.12), Self.material(Self.color(0x0E7490), emission: Self.color(0x67E8F9)))
                ring.eulerAngles.x = .pi / 2; holder.addChildNode(ring)
                let disc = Self.node(SCNCylinder(radius: 2.3, height: 0.02), Self.material(Self.color(0x1E1B4B, 0.75), rough: 0.1, emission: Self.color(0x6D28D9)))
                disc.eulerAngles.x = .pi / 2; disc.opacity = 0.75; holder.addChildNode(disc); spinners.append(disc)
                let pr = SCNNode(); pr.eulerAngles.x = .pi / 2; pr.addParticleSystem(particles(.portal, intensity: e.intensity)); holder.addChildNode(pr)
                let l = SCNNode(); l.light = SCNLight(); l.light!.type = .omni; l.light!.color = Self.color(0x8B5CF6); l.light!.intensity = 1600; l.light!.attenuationEndDistance = 16
                holder.addChildNode(l)
            case .explosion:
                holder.position.y += 0.5
                let l = SCNNode(); l.light = SCNLight(); l.light!.type = .omni; l.light!.color = Self.color(0xFFA24D); l.light!.intensity = 0; l.light!.attenuationEndDistance = 40
                l.name = "flash"; holder.addChildNode(l)
            case .magic:
                holder.position.y += 1.2; holder.addParticleSystem(particles(.magic, intensity: e.intensity))
                let l = SCNNode(); l.light = SCNLight(); l.light!.type = .omni; l.light!.color = Self.color(0xA78BFA); l.light!.intensity = 900; l.light!.attenuationEndDistance = 10; holder.addChildNode(l)
            case .energyBeam:
                let beam = Self.node(SCNCylinder(radius: 0.08, height: 30), Self.material(Self.color(0xFFFFFF), emission: Self.color(0x38BDF8)))
                beam.eulerAngles.x = .pi / 2; beam.position = Self.v(0, 1.4, -15); holder.addChildNode(beam); spinners.append(beam)
            case .lightning:
                break
            default:
                holder.addParticleSystem(particles(e.kind, intensity: e.intensity))
            }
            scene.rootNode.addChildNode(holder)
            timed.append((holder, e.start, e.end, e.kind))
        }
    }

    // MARK: camera
    func buildCamera() {
        let cam = SCNCamera()
        cam.zNear = 0.05; cam.zFar = 600; cam.wantsHDR = true; cam.wantsExposureAdaptation = false
        cam.exposureOffset = recipe.time == .night ? 0.6 : 0
        cam.bloomIntensity = recipe.time == .night || recipe.effects.contains { [.fire, .magic, .portal, .explosion].contains($0.kind) } ? 1.2 : 0.4
        cam.bloomThreshold = 0.8; cam.bloomBlurRadius = 10
        cam.vignettingIntensity = 0.6; cam.vignettingPower = 1.2
        cam.wantsDepthOfField = true; cam.fStop = 2.8; cam.apertureBladeCount = 7
        cam.motionBlurIntensity = 0.25
        cam.grainIntensity = 0.08; cam.grainScale = 1.5
        cam.saturation = 1.05; cam.contrast = 0.1
        cameraNode.camera = cam
        scene.rootNode.addChildNode(cameraNode)
    }

    func centroid(_ t: Double) -> SCNVector3 {
        guard !recipe.characters.isEmpty else { return Self.v(0, 1, 0) }
        var x = 0.0, y = 0.0, z = 0.0
        for i in recipe.characters.indices { let p = chor.pose(i, at: t); x += p.x; y += p.y; z += p.z }
        let n = Double(recipe.characters.count); return Self.v(x / n, y / n + 1.1, z / n)
    }

    func placeCamera(_ t: Double) {
        guard let shot = recipe.camera.last(where: { $0.start <= t }) ?? recipe.camera.first else { return }
        let u = min(1, max(0, (t - shot.start) / shot.duration))
        let target: SCNVector3
        var heading = 0.0, distance = 6.0
        if let ti = shot.target, recipe.characters.indices.contains(ti) {
            let p = chor.pose(ti, at: t); target = Self.v(p.x, p.y + 1.25, p.z); heading = p.heading
        } else { target = centroid(t) }
        let tx = Double(target.x), ty = Double(target.y), tz = Double(target.z)
        var eye: (Double, Double, Double)
        var fov = 45.0
        switch shot.shot {
        case .establishing:
            let a = 0.5 - 0.25 * u; distance = 34 - 8 * u
            eye = (tx + sin(a) * distance, ty + 12 - 4 * u, tz + cos(a) * distance); fov = 50
        case .wide: eye = (tx + 2, ty + 2.5, tz + 13); distance = 13
        case .tracking: eye = (tx + 6.5, ty + 0.4, tz + 1.5 - 1.5 * u); distance = 6.7; fov = 38
        case .follow: eye = (tx - sin(heading) * 5.5, ty + 1.4, tz - cos(heading) * 5.5); distance = 5.6; fov = 42
        case .orbit:
            let a = 0.3 + u * 2.2; eye = (tx + sin(a) * 6, ty + 0.9, tz + cos(a) * 6); distance = 6; fov = 36
        case .dolly: distance = 10 - 6 * u; eye = (tx + sin(heading) * distance, ty + 0.2, tz + cos(heading) * distance); fov = 34
        case .crane: eye = (tx + 4, ty - 0.6 + 12 * u, tz + 9); distance = 10
        case .closeUp:
            distance = 1.7; let h = heading + 0.35; eye = (tx + sin(h) * distance, ty + 0.35, tz + cos(h) * distance); fov = 28
        case .overShoulder:
            let other = recipe.characters.count > 1 ? 1 : 0
            let o = chor.pose(other, at: t)
            let dx = tx - o.x, dz = tz - o.z, l = max(0.1, hypot(dx, dz))
            eye = (o.x - dx / l * 1.3 + dz / l * 0.55, o.y + 1.65, o.z - dz / l * 1.3 - dx / l * 0.55); distance = l + 1.3; fov = 32
        }
        // Line of sight: if scenery blocks the view, pull the camera in front of the first obstruction.
        let from = Self.v(tx, ty, tz), to = Self.v(eye.0, eye.1, eye.2)
        let hits = scene.rootNode.hitTestWithSegment(from: from, to: to, options: [SCNHitTestOption.searchMode.rawValue: SCNHitTestSearchMode.all.rawValue,
                                                                                 SCNHitTestOption.backFaceCulling.rawValue: false, SCNHitTestOption.ignoreHiddenNodes.rawValue: true])
        let total = hypot(hypot(eye.0 - tx, eye.1 - ty), eye.2 - tz)
        var nearest = total
        for h in hits {
            if rigs.contains(where: { h.node.isDescendant(of: $0.root) }) || h.node.camera != nil { continue }
            let p = h.worldCoordinates
            let d = hypot(hypot(Double(p.x) - tx, Double(p.y) - ty), Double(p.z) - tz)
            if d > 1.2 { nearest = min(nearest, d) }
        }
        if nearest < total - 0.01 {
            let k = max(1.0, nearest - 0.6) / total
            eye = (tx + (eye.0 - tx) * k, ty + (eye.1 - ty) * k, tz + (eye.2 - tz) * k)
            distance = max(1.0, nearest - 0.6)
        }
        let ground = chor.terrain.height(eye.0, eye.2) + 0.4
        cameraNode.position = Self.v(eye.0, max(eye.1, ground), eye.2)
        cameraNode.look(at: target)
        cameraNode.camera?.fieldOfView = CGFloat(fov)
        cameraNode.camera?.focusDistance = CGFloat(distance)
        cameraNode.camera?.fStop = shot.shot == .establishing ? 11 : (shot.shot == .closeUp || shot.shot == .overShoulder ? 2.0 : 4)
    }

    // MARK: per-frame update
    public func update(time t: Double) {
        for (i, r) in rigs.enumerated() { apply(chor.pose(i, at: t, mocap: mocap[i], legLength: r.legLength), to: r) }
        for e in timed {
            let active = t >= e.start && t <= e.end
            e.node.isHidden = !active && e.kind != .explosion
            if e.kind == .explosion {
                let dt = t - e.start
                if dt >= 0 && dt < 1 / 30 && (e.node.particleSystems ?? []).isEmpty {
                    e.node.addParticleSystem(particles(.explosion, intensity: 1))
                    let smoke = particles(.smoke, intensity: 3); smoke.emissionDuration = 1.5; smoke.loops = false; e.node.addParticleSystem(smoke)
                }
                if let flash = e.node.childNode(withName: "flash", recursively: false) { flash.light?.intensity = dt >= 0 ? CGFloat(max(0, 8000 * exp(-dt * 4))) : 0 }
            }
            if let fl = e.node.childNode(withName: "flicker", recursively: true) { fl.light?.intensity = CGFloat(1100 + 500 * sin(t * 23) * sin(t * 7.3)) }
        }
        for s in spinners { s.eulerAngles.y = SF(t * 1.4) }
        if let storm = recipe.effects.first(where: { $0.kind == .lightning }) {
            let k = (t - storm.start - 2).truncatingRemainder(dividingBy: 5.5)
            lightningLight.light?.intensity = t > storm.start + 2 && k >= 0 && k < 0.25 ? CGFloat((k < 0.08 || (k > 0.14 && k < 0.2)) ? 6000 : 0) : 0
        }
        placeCamera(t)
    }

    // MARK: offline render
    /// Renders the recipe to a movie with the procedural SFX soundtrack.
    public func render(to sink: FrameSink, width: Int, height: Int, fps: Double = 24, device: MTLDevice? = MTLCreateSystemDefaultDevice(),
                       progress: (Double) -> Void = { _ in }, shouldStop: () -> Bool = { false }) throws -> URL {
        guard let device else { throw NSError(domain: "WorldScene", code: 1, userInfo: [NSLocalizedDescriptionKey: "No Metal GPU available for 3D rendering."]) }
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = cameraNode
        renderer.autoenablesDefaultLighting = false
        let frames = Int(recipe.duration * fps)
        for i in 0..<frames {
            if shouldStop() { break }
            let t = Double(i) / fps
            update(time: t)
            renderer.sceneTime = t
            let img = renderer.snapshot(atTime: t, with: CGSize(width: width, height: height), antialiasingMode: .multisampling4X)
            #if canImport(UIKit)
            guard let cg = img.cgImage else { continue }
            #else
            guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            #endif
            try sink.append(ImageBridge.rgba(cg), index: i)
            progress(Double(i + 1) / Double(frames))
        }
        return try sink.finish(audio: SFXSynth.render(recipe))
    }
}
#endif

#if canImport(SceneKit)
extension SCNNode {
    func isDescendant(of ancestor: SCNNode) -> Bool {
        var n: SCNNode? = self
        while let c = n { if c === ancestor { return true }; n = c.parent }
        return false
    }
}
#endif
