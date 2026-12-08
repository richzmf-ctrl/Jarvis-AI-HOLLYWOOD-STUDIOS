import Foundation
import SceneKit
import UIKit
import Metal

/// Procedural 3D sets built with SceneKit and rendered on the iPhone GPU (Metal). Geometry, materials, lights and
/// particle systems are generated in code — no downloaded assets. This is real CGI rendering, not photoreal video.
enum CGISet: String, CaseIterable, Identifiable, Codable {
    case swimmingPool = "Olympic Swimming Pool"
    case livingRoom = "Living Room (Christmas)"
    case cityStreet = "City Street at Night"
    case stadium = "Stadium under Floodlights"
    case spaceStation = "Space Station"
    case fantasyPortal = "Fantasy Portal"
    case forest = "Forest Clearing"
    case underwater = "Underwater"
    var id: String { rawValue }

    static func suggested(for text: String) -> CGISet {
        let s = text.lowercased()
        if s.contains("underwater") { return .underwater }
        if s.contains("pool") || s.contains("aquatic") || s.contains("swim") { return .swimmingPool }
        if s.contains("christmas") || s.contains("living") || s.contains("house") || s.contains("home") || s.contains("room") || s.contains("kitchen") { return .livingRoom }
        if s.contains("street") || s.contains("city") || s.contains("road") || s.contains("alley") { return .cityStreet }
        if s.contains("stadium") || s.contains("field") || s.contains("arena") || s.contains("track") { return .stadium }
        if s.contains("space") || s.contains("ship") || s.contains("station") || s.contains("planet") { return .spaceStation }
        if s.contains("portal") || s.contains("magic") || s.contains("realm") || s.contains("castle") { return .fantasyPortal }
        if s.contains("forest") || s.contains("wood") || s.contains("park") || s.contains("ext.") { return .forest }
        return .livingRoom
    }
}

enum CGISetBuilder {
    static let cameraName = "zmf.camera"

    /// Is GPU rendering available here? (Always true on iPhone; may be false in some simulators/CI hosts.)
    static var isAvailable: Bool { MTLCreateSystemDefaultDevice() != nil }

    static func build(_ set: CGISet, seed: Int, night: Bool = false) -> SCNScene {
        let scene = SCNScene()
        var rng = SeededRandom(seed: UInt64(truncatingIfNeeded: seed))
        let root = scene.rootNode

        let cam = SCNCamera()
        cam.fieldOfView = 50
        cam.zNear = 0.05
        cam.zFar = 400
        cam.wantsHDR = true
        cam.bloomIntensity = 0.6
        cam.bloomThreshold = 0.8
        cam.wantsDepthOfField = false
        cam.vignettingIntensity = 0.4
        let camNode = SCNNode()
        camNode.name = cameraName
        camNode.camera = cam
        camNode.position = SCNVector3(0, 1.6, 6)
        root.addChildNode(camNode)

        @discardableResult func box(_ w: CGFloat, _ h: CGFloat, _ l: CGFloat, _ color: UIColor, at p: SCNVector3, emission: UIColor? = nil, rough: CGFloat = 0.7) -> SCNNode {
            let g = SCNBox(width: w, height: h, length: l, chamferRadius: min(w, h, l) * 0.02)
            g.firstMaterial = material(color, emission: emission, rough: rough)
            let n = SCNNode(geometry: g); n.position = p; root.addChildNode(n); return n
        }
        @discardableResult func light(_ type: SCNLight.LightType, _ color: UIColor, _ intensity: CGFloat, at p: SCNVector3, shadows: Bool = false) -> SCNNode {
            let l = SCNLight(); l.type = type; l.color = color; l.intensity = intensity; l.castsShadow = shadows
            if shadows { l.shadowMode = .deferred; l.shadowRadius = 6; l.shadowSampleCount = 8 }
            let n = SCNNode(); n.light = l; n.position = p; root.addChildNode(n); return n
        }
        func addFloor(_ color: UIColor, reflect: CGFloat, texture: UIImage? = nil) {
            let f = SCNFloor(); f.reflectivity = reflect; f.reflectionFalloffEnd = 6
            f.firstMaterial = material(color, rough: 0.4)
            if let texture { f.firstMaterial?.diffuse.contents = texture; f.firstMaterial?.diffuse.contentsTransform = SCNMatrix4MakeScale(40, 40, 1); f.firstMaterial?.diffuse.wrapS = .repeat; f.firstMaterial?.diffuse.wrapT = .repeat }
            root.addChildNode(SCNNode(geometry: f))
        }
        let ambient = light(.ambient, UIColor(white: 1, alpha: 1), night ? 120 : 300, at: SCNVector3(0, 10, 0))

        switch set {
        case .swimmingPool:
            scene.background.contents = UIColor(red: 0.05, green: 0.08, blue: 0.12, alpha: 1)
            addFloor(UIColor(white: 0.85, alpha: 1), reflect: 0.15, texture: tileTexture(UIColor(white: 0.92, alpha: 1), grout: UIColor(white: 0.7, alpha: 1)))
            let water = SCNBox(width: 25, height: 0.05, length: 14, chamferRadius: 0)
            let wm = material(UIColor(red: 0.1, green: 0.55, blue: 0.75, alpha: 0.82), rough: 0.05)
            wm.transparency = 0.85; wm.metalness.contents = 0.2
            wm.normal.contents = noiseTexture(seed: seed); wm.normal.contentsTransform = SCNMatrix4MakeScale(6, 6, 1); wm.normal.wrapS = .repeat; wm.normal.wrapT = .repeat
            water.firstMaterial = wm
            let wn = SCNNode(geometry: water); wn.position = SCNVector3(0, 0.02, -9); root.addChildNode(wn)
            wn.runAction(.repeatForever(.sequence([.moveBy(x: 0.05, y: 0.01, z: 0, duration: 1.2), .moveBy(x: -0.05, y: -0.01, z: 0, duration: 1.2)])))
            for i in 0..<9 {
                let x = -10 + Double(i) * 2.5
                let rope = SCNCylinder(radius: 0.06, height: 14)
                rope.firstMaterial = material(i % 2 == 0 ? .red : .white, rough: 0.5)
                let rn = SCNNode(geometry: rope); rn.eulerAngles.x = .pi / 2; rn.position = SCNVector3(x, 0.08, -9); root.addChildNode(rn)
            }
            _ = box(40, 12, 0.5, UIColor(red: 0.2, green: 0.25, blue: 0.32, alpha: 1), at: SCNVector3(0, 6, -20))
            for row in 0..<5 { _ = box(30, 0.5, 1, UIColor(red: 0.15, green: 0.3, blue: 0.6, alpha: 1), at: SCNVector3(0, 0.25 + Double(row) * 0.6, -17.5 + Double(row) * 0.8)) }
            for i in 0..<6 { _ = light(.omni, UIColor(red: 0.95, green: 0.97, blue: 1, alpha: 1), 500, at: SCNVector3(-12 + Double(i) * 5, 9, -8)) }
            light(.directional, .white, 600, at: SCNVector3(3, 10, 4), shadows: true).eulerAngles = SCNVector3(-1.1, 0.3, 0)
        case .livingRoom:
            scene.background.contents = UIColor(red: 0.1, green: 0.07, blue: 0.05, alpha: 1)
            addFloor(UIColor(red: 0.45, green: 0.3, blue: 0.2, alpha: 1), reflect: 0.08, texture: plankTexture())
            _ = box(14, 6, 0.2, UIColor(red: 0.55, green: 0.42, blue: 0.32, alpha: 1), at: SCNVector3(0, 3, -6))
            _ = box(0.2, 6, 12, UIColor(red: 0.5, green: 0.38, blue: 0.3, alpha: 1), at: SCNVector3(-7, 3, 0))
            _ = box(3.2, 2, 0.1, UIColor(red: 0.08, green: 0.12, blue: 0.25, alpha: 1), at: SCNVector3(3.5, 3, -5.85), emission: UIColor(red: 0.1, green: 0.15, blue: 0.35, alpha: 1))
            _ = box(3.6, 0.8, 1.2, UIColor(red: 0.55, green: 0.12, blue: 0.12, alpha: 1), at: SCNVector3(2.5, 0.4, -3.8))
            _ = box(3.6, 1.0, 0.3, UIColor(red: 0.5, green: 0.1, blue: 0.1, alpha: 1), at: SCNVector3(2.5, 1.1, -4.3))
            let fire = box(2.2, 1.6, 0.6, UIColor(white: 0.25, alpha: 1), at: SCNVector3(-3.5, 0.8, -5.6))
            let hearth = SCNNode(); hearth.position = SCNVector3(0, -0.4, 0.35); fire.addChildNode(hearth)
            hearth.addParticleSystem(particles(.fire))
            _ = light(.omni, UIColor(red: 1, green: 0.55, blue: 0.2, alpha: 1), 700, at: SCNVector3(-3.5, 1, -4.6))
            // Christmas tree: stacked cones + emissive baubles.
            for (i, r) in [1.3, 1.0, 0.7].enumerated() {
                let c = SCNCone(topRadius: 0, bottomRadius: r, height: 1.4)
                c.firstMaterial = material(UIColor(red: 0.05, green: 0.3, blue: 0.12, alpha: 1))
                let n = SCNNode(geometry: c); n.position = SCNVector3(-5, 1.0 + Double(i) * 0.75, -4); root.addChildNode(n)
            }
            for _ in 0..<40 {
                let s = SCNSphere(radius: 0.05)
                let col = [UIColor.red, .yellow, UIColor(red: 1, green: 0.85, blue: 0.4, alpha: 1), .cyan][Int(rng.next() % 4)]
                s.firstMaterial = material(col, emission: col)
                let h = rng.unit() * 2.1, ang = rng.unit() * 2 * .pi, rad = (1 - h / 2.4) * 1.2
                let n = SCNNode(geometry: s); n.position = SCNVector3(-5 + cos(ang) * rad, 0.5 + h, -4 + sin(ang) * rad); root.addChildNode(n)
            }
            _ = light(.spot, UIColor(red: 1, green: 0.85, blue: 0.65, alpha: 1), 900, at: SCNVector3(2, 5, 3), shadows: true).look(at: SCNVector3(0, 1, -2))
        case .cityStreet:
            scene.background.contents = UIColor(red: 0.02, green: 0.03, blue: 0.08, alpha: 1)
            addFloor(UIColor(white: 0.08, alpha: 1), reflect: 0.35)
            _ = box(4, 0.15, 80, UIColor(white: 0.25, alpha: 1), at: SCNVector3(-5, 0.07, -20))
            _ = box(4, 0.15, 80, UIColor(white: 0.25, alpha: 1), at: SCNVector3(5, 0.07, -20))
            for side in [-1.0, 1.0] {
                var z = 0.0
                while z > -60 {
                    let w = 4 + rng.unit() * 4, h = 8 + rng.unit() * 22
                    let b = box(5, h, w, UIColor(white: 0.1 + rng.unit() * 0.08, alpha: 1), at: SCNVector3(side * 10, h / 2, z - w / 2))
                    b.geometry?.firstMaterial?.emission.contents = windowTexture(seed: Int(rng.next() % 10_000))
                    z -= w + 0.3
                }
                for k in 0..<6 {
                    let zz = -Double(k) * 10 - 2
                    _ = box(0.12, 5, 0.12, UIColor(white: 0.2, alpha: 1), at: SCNVector3(side * 6.5, 2.5, zz))
                    _ = box(0.5, 0.15, 0.3, .white, at: SCNVector3(side * 6.2, 5, zz), emission: UIColor(red: 1, green: 0.8, blue: 0.5, alpha: 1))
                    _ = light(.omni, UIColor(red: 1, green: 0.75, blue: 0.45, alpha: 1), 300, at: SCNVector3(side * 6, 4.8, zz))
                }
            }
            ambient.light?.intensity = 80
        case .stadium:
            scene.background.contents = UIColor(red: 0.03, green: 0.04, blue: 0.08, alpha: 1)
            addFloor(UIColor(red: 0.12, green: 0.45, blue: 0.15, alpha: 1), reflect: 0.02, texture: stripeTexture())
            for i in 0..<8 {
                let a = Double(i) / 8 * 2 * .pi
                let stand = box(18, 8, 4, UIColor(red: 0.25, green: 0.25, blue: 0.3, alpha: 1), at: SCNVector3(cos(a) * 40, 4, sin(a) * 40 - 10))
                stand.eulerAngles.y = Float(-a + .pi / 2)
                stand.geometry?.firstMaterial?.diffuse.contents = crowdTexture(seed: seed + i)
                _ = light(.spot, .white, 1400, at: SCNVector3(cos(a) * 35, 22, sin(a) * 35 - 10), shadows: i == 0).look(at: SCNVector3(0, 0, -10))
                _ = box(1.6, 0.6, 0.3, .white, at: SCNVector3(cos(a) * 36, 22.5, sin(a) * 36 - 10), emission: .white)
            }
        case .spaceStation:
            scene.background.contents = starfield(seed: seed)
            let planet = SCNSphere(radius: 30)
            planet.firstMaterial = material(UIColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1), emission: UIColor(red: 0.02, green: 0.05, blue: 0.12, alpha: 1))
            planet.firstMaterial?.diffuse.contents = noiseTexture(seed: seed, tint: UIColor(red: 0.25, green: 0.5, blue: 0.9, alpha: 1))
            let pn = SCNNode(geometry: planet); pn.position = SCNVector3(-30, -10, -90); root.addChildNode(pn)
            pn.runAction(.repeatForever(.rotateBy(x: 0, y: 0.2, z: 0, duration: 10)))
            addFloor(UIColor(white: 0.3, alpha: 1), reflect: 0.25)
            for i in 0..<8 {
                let z = -Double(i) * 3
                let frame = box(7, 0.3, 0.4, UIColor(white: 0.45, alpha: 1), at: SCNVector3(0, 4, z), rough: 0.3)
                frame.geometry?.firstMaterial?.metalness.contents = 0.8
                _ = box(0.3, 4, 0.4, UIColor(white: 0.45, alpha: 1), at: SCNVector3(-3.5, 2, z), rough: 0.3)
                _ = box(0.3, 4, 0.4, UIColor(white: 0.45, alpha: 1), at: SCNVector3(3.5, 2, z), rough: 0.3)
                _ = box(0.1, 0.08, 0.36, .cyan, at: SCNVector3(-3.3, 3.6, z), emission: UIColor(red: 0.3, green: 0.9, blue: 1, alpha: 1))
                _ = light(.omni, UIColor(red: 0.5, green: 0.85, blue: 1, alpha: 1), 250, at: SCNVector3(0, 3.5, z))
            }
            light(.directional, UIColor(red: 1, green: 0.95, blue: 0.9, alpha: 1), 800, at: SCNVector3(-10, 5, -5)).eulerAngles = SCNVector3(-0.4, -0.9, 0)
        case .fantasyPortal:
            scene.background.contents = UIColor(red: 0.05, green: 0.02, blue: 0.1, alpha: 1)
            scene.fogColor = UIColor(red: 0.2, green: 0.1, blue: 0.3, alpha: 1); scene.fogStartDistance = 8; scene.fogEndDistance = 40
            addFloor(UIColor(red: 0.2, green: 0.18, blue: 0.22, alpha: 1), reflect: 0.1, texture: noiseTexture(seed: seed, tint: UIColor(red: 0.35, green: 0.3, blue: 0.4, alpha: 1)))
            let ring = SCNTorus(ringRadius: 2.2, pipeRadius: 0.25)
            ring.firstMaterial = material(UIColor(white: 0.4, alpha: 1))
            let rn = SCNNode(geometry: ring); rn.eulerAngles.x = .pi / 2; rn.position = SCNVector3(0, 2.4, -6); root.addChildNode(rn)
            let disc = SCNCylinder(radius: 2.0, height: 0.02)
            disc.firstMaterial = material(UIColor(red: 0.5, green: 0.2, blue: 1, alpha: 0.85), emission: UIColor(red: 0.55, green: 0.25, blue: 1, alpha: 1))
            disc.firstMaterial?.emission.contents = swirlTexture()
            let dn = SCNNode(geometry: disc); dn.eulerAngles.x = .pi / 2; dn.position = SCNVector3(0, 2.4, -6); root.addChildNode(dn)
            dn.runAction(.repeatForever(.rotateBy(x: 0, y: 1.2, z: 0, duration: 1)))
            let sparkle = SCNNode(); sparkle.position = SCNVector3(0, 2.4, -5.8); root.addChildNode(sparkle)
            sparkle.addParticleSystem(particles(.magic))
            _ = light(.omni, UIColor(red: 0.6, green: 0.3, blue: 1, alpha: 1), 1200, at: SCNVector3(0, 2.4, -5))
            for _ in 0..<14 {
                let r = SCNSphere(radius: CGFloat(0.3 + rng.unit() * 0.8))
                r.firstMaterial = material(UIColor(white: 0.3 + rng.unit() * 0.15, alpha: 1))
                let n = SCNNode(geometry: r); n.position = SCNVector3(-10 + rng.unit() * 20, 0.2, -3 - rng.unit() * 12); root.addChildNode(n)
            }
        case .forest:
            scene.background.contents = night ? UIColor(red: 0.02, green: 0.03, blue: 0.06, alpha: 1) : UIColor(red: 0.55, green: 0.7, blue: 0.85, alpha: 1)
            scene.fogColor = night ? UIColor(red: 0.05, green: 0.07, blue: 0.1, alpha: 1) : UIColor(red: 0.6, green: 0.7, blue: 0.75, alpha: 1)
            scene.fogStartDistance = 10; scene.fogEndDistance = 60
            addFloor(UIColor(red: 0.2, green: 0.32, blue: 0.12, alpha: 1), reflect: 0, texture: noiseTexture(seed: seed, tint: UIColor(red: 0.25, green: 0.38, blue: 0.15, alpha: 1)))
            for _ in 0..<70 {
                let x = -30 + rng.unit() * 60, z = -4 - rng.unit() * 50
                if abs(x) < 3 && z > -12 { continue }
                let h = 4 + rng.unit() * 6
                _ = box(0.35, h, 0.35, UIColor(red: 0.3, green: 0.2, blue: 0.12, alpha: 1), at: SCNVector3(x, h / 2, z))
                let crown = SCNCone(topRadius: 0, bottomRadius: CGFloat(1.2 + rng.unit()), height: CGFloat(h * 0.8))
                crown.firstMaterial = material(UIColor(red: 0.08, green: 0.25 + rng.unit() * 0.15, blue: 0.1, alpha: 1))
                let cn = SCNNode(geometry: crown); cn.position = SCNVector3(x, h * 0.85, z); root.addChildNode(cn)
            }
            let sun = light(.directional, night ? UIColor(red: 0.5, green: 0.6, blue: 0.9, alpha: 1) : UIColor(red: 1, green: 0.9, blue: 0.75, alpha: 1), night ? 250 : 1100, at: SCNVector3(10, 20, 5), shadows: true)
            sun.eulerAngles = SCNVector3(-0.8, 0.5, 0)
            let motes = SCNNode(); motes.position = SCNVector3(0, 2, -4); root.addChildNode(motes)
            motes.addParticleSystem(particles(.dust))
        case .underwater:
            scene.background.contents = UIColor(red: 0.0, green: 0.18, blue: 0.3, alpha: 1)
            scene.fogColor = UIColor(red: 0.0, green: 0.22, blue: 0.35, alpha: 1); scene.fogStartDistance = 2; scene.fogEndDistance = 25
            addFloor(UIColor(red: 0.6, green: 0.55, blue: 0.4, alpha: 1), reflect: 0, texture: noiseTexture(seed: seed, tint: UIColor(red: 0.7, green: 0.62, blue: 0.45, alpha: 1)))
            for _ in 0..<25 {
                let r = SCNSphere(radius: CGFloat(0.3 + rng.unit() * 1.2))
                r.firstMaterial = material(UIColor(red: 0.3, green: 0.35, blue: 0.3, alpha: 1))
                let n = SCNNode(geometry: r); n.position = SCNVector3(-15 + rng.unit() * 30, 0, -3 - rng.unit() * 20); n.scale.y = 0.6; root.addChildNode(n)
            }
            let caustic = light(.spot, UIColor(red: 0.6, green: 0.95, blue: 1, alpha: 1), 1500, at: SCNVector3(0, 15, -4), shadows: false)
            caustic.light?.spotOuterAngle = 90
            caustic.look(at: SCNVector3(0, 0, -6))
            let bubbles = SCNNode(); bubbles.position = SCNVector3(0, 0, -3); root.addChildNode(bubbles)
            bubbles.addParticleSystem(particles(.bubbles))
            ambient.light?.color = UIColor(red: 0.3, green: 0.6, blue: 0.8, alpha: 1)
        }
        return scene
    }

    // MARK: Camera moves (shared with the 2.5D compositor so both feel the same)

    /// Places the virtual camera for progress `p` (0…1) of the shot.
    static func placeCamera(in scene: SCNScene, move: CameraMove, type: ShotType, p: Double, t: Double, seed: Int) {
        guard let cam = scene.rootNode.childNode(withName: cameraName, recursively: false) else { return }
        let dist: Double
        switch type {
        case .establishing: dist = 14
        case .wide: dist = 9
        case .medium, .tracking, .handheld, .dolly, .staticShot, .pov: dist = 6
        case .overShoulder: dist = 4.5
        case .closeUp, .reaction: dist = 3.5
        case .extremeCloseUp: dist = 2.5
        }
        let e = p * p * (3 - 2 * p)
        var x = 0.0, y = type == .establishing ? 4.0 : 1.6, z = dist
        var yaw = 0.0, pitch = type == .establishing ? -0.22 : -0.04
        switch move {
        case .pushIn: z = dist * (1 - 0.18 * e)
        case .pullOut: z = dist * (0.85 + 0.2 * e)
        case .panLeft: yaw = 0.18 - 0.36 * e
        case .panRight: yaw = -0.18 + 0.36 * e
        case .dolly: x = -1.5 + 3 * e
        case .crane: y += 2.5 * (1 - e); pitch -= 0.25 * (1 - e)
        case .handheld:
            let o = VFXLibrary.shakeOffset(t: t * 0.35, amplitude: 0.05, seed: UInt64(seed))
            x += Double(o.x); y += Double(o.y)
        case .orbit:
            let a = -0.35 + 0.7 * e
            x = sin(a) * dist; z = cos(a) * dist; yaw = a
        case .still: break
        }
        cam.position = SCNVector3(x, y, z - 2)
        cam.eulerAngles = SCNVector3(pitch, yaw, 0)
    }

    /// Renders one frame of the set with Metal. Returns nil if GPU rendering is unavailable.
    final class FrameRenderer {
        let renderer: SCNRenderer
        let scene: SCNScene
        init?(scene: SCNScene) {
            guard let device = MTLCreateSystemDefaultDevice() else { return nil }
            renderer = SCNRenderer(device: device, options: nil)
            renderer.scene = scene
            renderer.pointOfView = scene.rootNode.childNode(withName: CGISetBuilder.cameraName, recursively: false)
            renderer.autoenablesDefaultLighting = false
            self.scene = scene
        }
        func frame(at t: Double, size: CGSize) -> CGImage? {
            renderer.snapshot(atTime: t, with: size, antialiasingMode: .multisampling4X).cgImage
        }
    }

    // MARK: Materials & procedural textures

    static func material(_ color: UIColor, emission: UIColor? = nil, rough: CGFloat = 0.7) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color
        m.roughness.contents = rough
        if let emission { m.emission.contents = emission }
        return m
    }

    static func texture(_ size: Int = 256, _ draw: (CGContext, CGFloat) -> Void) -> UIImage {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: f).image { ctx in draw(ctx.cgContext, CGFloat(size)) }
    }

    static func tileTexture(_ tile: UIColor, grout: UIColor) -> UIImage {
        texture(128) { c, s in
            c.setFillColor(grout.cgColor); c.fill(CGRect(x: 0, y: 0, width: s, height: s))
            c.setFillColor(tile.cgColor)
            for i in 0..<4 { for j in 0..<4 { c.fill(CGRect(x: CGFloat(i) * s / 4 + 2, y: CGFloat(j) * s / 4 + 2, width: s / 4 - 4, height: s / 4 - 4)) } }
        }
    }

    static func plankTexture() -> UIImage {
        texture(256) { c, s in
            for i in 0..<8 {
                let shade = 0.35 + 0.08 * Double((i * 37) % 5) / 4
                c.setFillColor(UIColor(red: shade * 1.3, green: shade * 0.9, blue: shade * 0.6, alpha: 1).cgColor)
                c.fill(CGRect(x: 0, y: CGFloat(i) * s / 8, width: s, height: s / 8 - 2))
            }
        }
    }

    static func stripeTexture() -> UIImage {
        texture(128) { c, s in
            c.setFillColor(UIColor(red: 0.13, green: 0.47, blue: 0.16, alpha: 1).cgColor); c.fill(CGRect(x: 0, y: 0, width: s, height: s / 2))
            c.setFillColor(UIColor(red: 0.11, green: 0.41, blue: 0.14, alpha: 1).cgColor); c.fill(CGRect(x: 0, y: s / 2, width: s, height: s / 2))
        }
    }

    static func noiseTexture(seed: Int, tint: UIColor = UIColor(white: 0.5, alpha: 1)) -> UIImage {
        var rng = SeededRandom(seed: UInt64(truncatingIfNeeded: seed &+ 11))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        tint.getRed(&r, green: &g, blue: &b, alpha: &a)
        return texture(128) { c, s in
            let cell = s / 32
            for i in 0..<32 { for j in 0..<32 {
                let k = 0.8 + 0.4 * rng.unit()
                c.setFillColor(UIColor(red: r * k, green: g * k, blue: b * k, alpha: 1).cgColor)
                c.fill(CGRect(x: CGFloat(i) * cell, y: CGFloat(j) * cell, width: cell, height: cell))
            } }
        }
    }

    static func windowTexture(seed: Int) -> UIImage {
        var rng = SeededRandom(seed: UInt64(seed))
        return texture(128) { c, s in
            c.setFillColor(UIColor.black.cgColor); c.fill(CGRect(x: 0, y: 0, width: s, height: s))
            for i in 0..<6 { for j in 0..<10 where rng.unit() > 0.45 {
                c.setFillColor(UIColor(red: 1, green: 0.8 + 0.2 * rng.unit(), blue: 0.45 + 0.3 * rng.unit(), alpha: 0.9).cgColor)
                c.fill(CGRect(x: CGFloat(i) * s / 6 + 4, y: CGFloat(j) * s / 10 + 3, width: s / 6 - 8, height: s / 10 - 6))
            } }
        }
    }

    static func crowdTexture(seed: Int) -> UIImage {
        var rng = SeededRandom(seed: UInt64(truncatingIfNeeded: seed))
        return texture(256) { c, s in
            c.setFillColor(UIColor(white: 0.15, alpha: 1).cgColor); c.fill(CGRect(x: 0, y: 0, width: s, height: s))
            for _ in 0..<900 {
                c.setFillColor(UIColor(hue: rng.unit(), saturation: 0.6, brightness: 0.4 + 0.5 * rng.unit(), alpha: 1).cgColor)
                let x = rng.unit() * Double(s), y = rng.unit() * Double(s)
                c.fillEllipse(in: CGRect(x: x, y: y, width: 4, height: 5))
            }
        }
    }

    static func swirlTexture() -> UIImage {
        texture(256) { c, s in
            c.setFillColor(UIColor.black.cgColor); c.fill(CGRect(x: 0, y: 0, width: s, height: s))
            c.setLineWidth(5)
            for k in 0..<18 {
                c.setStrokeColor(UIColor(hue: 0.75 + 0.1 * Double(k % 3) / 3, saturation: 0.7, brightness: 1, alpha: 0.7).cgColor)
                let r = CGFloat(k) * s / 38
                c.addArc(center: CGPoint(x: s / 2, y: s / 2), radius: r, startAngle: CGFloat(k), endAngle: CGFloat(k) + 4, clockwise: false)
                c.strokePath()
            }
        }
    }

    static func starfield(seed: Int) -> UIImage {
        var rng = SeededRandom(seed: UInt64(truncatingIfNeeded: seed &+ 3))
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 1024, height: 512), format: f).image { ctx in
            UIColor.black.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 1024, height: 512))
            for _ in 0..<900 {
                let r = rng.unit() * 1.6 + 0.3
                UIColor(white: 1, alpha: 0.4 + 0.6 * rng.unit()).setFill()
                ctx.cgContext.fillEllipse(in: CGRect(x: rng.unit() * 1024, y: rng.unit() * 512, width: r, height: r))
            }
        }
    }

    static func dot(_ color: UIColor) -> UIImage {
        texture(32) { c, s in
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [color.cgColor, color.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
            c.drawRadialGradient(g, startCenter: CGPoint(x: s / 2, y: s / 2), startRadius: 0, endCenter: CGPoint(x: s / 2, y: s / 2), endRadius: s / 2, options: [])
        }
    }

    enum ParticleKind { case fire, magic, dust, bubbles }

    static func particles(_ kind: ParticleKind) -> SCNParticleSystem {
        let p = SCNParticleSystem()
        p.loops = true
        p.warmupDuration = 2
        p.blendMode = .additive
        p.isLightingEnabled = false
        switch kind {
        case .fire:
            p.particleImage = dot(UIColor(red: 1, green: 0.55, blue: 0.15, alpha: 1))
            p.birthRate = 160; p.particleLifeSpan = 0.7; p.particleVelocity = 0.9; p.spreadingAngle = 12
            p.emitterShape = SCNBox(width: 1.2, height: 0.05, length: 0.2, chamferRadius: 0)
            p.particleSize = 0.25; p.particleSizeVariation = 0.1
            p.emittingDirection = SCNVector3(0, 1, 0)
        case .magic:
            p.particleImage = dot(UIColor(red: 0.75, green: 0.55, blue: 1, alpha: 1))
            p.birthRate = 220; p.particleLifeSpan = 2; p.particleVelocity = 0.6; p.spreadingAngle = 180
            p.emitterShape = SCNTorus(ringRadius: 2.1, pipeRadius: 0.1)
            p.particleSize = 0.06; p.particleSizeVariation = 0.04
        case .dust:
            p.particleImage = dot(UIColor(red: 1, green: 0.95, blue: 0.8, alpha: 0.7))
            p.birthRate = 40; p.particleLifeSpan = 8; p.particleVelocity = 0.05; p.spreadingAngle = 180
            p.emitterShape = SCNBox(width: 12, height: 4, length: 8, chamferRadius: 0)
            p.particleSize = 0.03
            p.blendMode = .alpha
        case .bubbles:
            p.particleImage = dot(UIColor(white: 1, alpha: 0.8))
            p.birthRate = 60; p.particleLifeSpan = 6; p.particleVelocity = 0.7; p.spreadingAngle = 10
            p.emitterShape = SCNBox(width: 12, height: 0.1, length: 8, chamferRadius: 0)
            p.particleSize = 0.05; p.particleSizeVariation = 0.04
            p.emittingDirection = SCNVector3(0, 1, 0)
            p.blendMode = .alpha
        }
        return p
    }
}

/// Camera moves used by both the CGI renderer and the 2.5D compositor.
enum CameraMove: String, CaseIterable, Identifiable, Codable {
    case still = "Locked off", pushIn = "Push in", pullOut = "Pull out", panLeft = "Pan left", panRight = "Pan right"
    case dolly = "Dolly (lateral)", crane = "Crane down", handheld = "Handheld", orbit = "Orbit"
    var id: String { rawValue }

    static func suggested(for type: ShotType) -> CameraMove {
        switch type {
        case .establishing: return .crane
        case .wide: return .panRight
        case .medium, .overShoulder: return .pushIn
        case .closeUp, .extremeCloseUp, .reaction: return .pushIn
        case .tracking: return .dolly
        case .handheld, .pov: return .handheld
        case .dolly: return .dolly
        case .staticShot: return .still
        }
    }
}
