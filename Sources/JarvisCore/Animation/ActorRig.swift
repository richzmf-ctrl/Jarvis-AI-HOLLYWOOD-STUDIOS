import Foundation

public enum HairStyle: String, Codable, CaseIterable, Sendable { case short, swept, curly, long, buzz, bun }
public enum BodyPose: String, Codable, CaseIterable, Sendable { case stand, talk, walk, run, sit, wave }

/// Visual identity of a stylised digital performer. Stored with the actor so every production renders the
/// same face, hair, eyes and costume (appearance continuity).
public struct ActorAppearance: Codable, Equatable, Sendable {
    public var name: String
    public var skin: RGB
    public var hair: RGB
    public var hairStyle: HairStyle
    public var eyes: RGB
    public var top: RGB
    public var bottom: RGB
    public var accent: RGB?          // scarf / jacket trim / team stripe
    public var heightScale: Double   // 1.0 ≈ 178 cm
    public var build: Double         // 0.85 slim … 1.2 broad
    public var lipColor: RGB { skin.mix(RGB(0.62, 0.25, 0.25), 0.45) }

    public init(name: String, skin: RGB, hair: RGB, hairStyle: HairStyle, eyes: RGB, top: RGB, bottom: RGB, accent: RGB? = nil, heightScale: Double = 1, build: Double = 1) {
        self.name = name; self.skin = skin; self.hair = hair; self.hairStyle = hairStyle; self.eyes = eyes; self.top = top; self.bottom = bottom
        self.accent = accent; self.heightScale = heightScale; self.build = build
    }

    static let skins: [String: RGB] = ["fair": RGB(0.98, 0.86, 0.78), "light": RGB(0.95, 0.80, 0.69), "medium": RGB(0.85, 0.66, 0.52),
                                       "olive": RGB(0.78, 0.62, 0.45), "tan": RGB(0.76, 0.56, 0.40), "brown": RGB(0.55, 0.37, 0.25), "dark": RGB(0.36, 0.24, 0.17)]
    static let hairs: [String: RGB] = ["blond": RGB(0.88, 0.75, 0.45), "blonde": RGB(0.88, 0.75, 0.45), "brown": RGB(0.36, 0.23, 0.13), "black": RGB(0.08, 0.07, 0.07),
                                       "auburn": RGB(0.55, 0.22, 0.12), "red": RGB(0.70, 0.25, 0.10), "ginger": RGB(0.78, 0.38, 0.15), "grey": RGB(0.65, 0.65, 0.65), "gray": RGB(0.65, 0.65, 0.65),
                                       "white": RGB(0.92, 0.92, 0.9), "dark": RGB(0.15, 0.10, 0.08), "light brown": RGB(0.55, 0.38, 0.22), "silver": RGB(0.78, 0.8, 0.82)]
    static let eyeColors: [String: RGB] = ["blue": RGB(0.25, 0.50, 0.80), "green": RGB(0.25, 0.55, 0.35), "brown": RGB(0.35, 0.20, 0.10), "hazel": RGB(0.50, 0.40, 0.20),
                                           "grey": RGB(0.50, 0.55, 0.60), "gray": RGB(0.50, 0.55, 0.60), "amber": RGB(0.75, 0.50, 0.15), "dark": RGB(0.15, 0.10, 0.08)]
    static let cloth: [String: RGB] = ["red": RGB(0.72, 0.12, 0.15), "navy": RGB(0.10, 0.15, 0.35), "blue": RGB(0.15, 0.35, 0.75), "green": RGB(0.12, 0.45, 0.25),
                                       "black": RGB(0.08, 0.08, 0.09), "white": RGB(0.92, 0.92, 0.92), "grey": RGB(0.45, 0.46, 0.48), "gray": RGB(0.45, 0.46, 0.48),
                                       "cream": RGB(0.93, 0.88, 0.76), "burgundy": RGB(0.45, 0.08, 0.15), "gold": RGB(0.85, 0.68, 0.2), "denim": RGB(0.22, 0.32, 0.52),
                                       "purple": RGB(0.42, 0.22, 0.6), "pink": RGB(0.92, 0.55, 0.65), "orange": RGB(0.9, 0.5, 0.15), "brown": RGB(0.40, 0.27, 0.16)]

    static func find<T>(_ text: String, _ table: [String: T]) -> T? {
        let t = text.lowercased()
        return table.keys.sorted { $0.count > $1.count }.first { t.contains($0) }.flatMap { table[$0] }
    }

    /// Derives a consistent appearance from a stored actor profile (text descriptions), with a name-seeded fallback.
    public static func from(name: String, appearance: String = "", hair hairText: String = "", eyeColor: String = "",
                            wardrobe: [String] = [], heightCm: Int? = nil, build buildText: String = "") -> ActorAppearance {
        var h: UInt64 = 14695981039346656037
        for b in name.uppercased().utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        var r = SplitMix64(seed: h)
        let skin = find(appearance, skins) ?? r.pick(Array(skins.values).sorted { $0.r > $1.r })
        let hairC = find(hairText, hairs) ?? r.pick([hairs["brown"]!, hairs["black"]!, hairs["blond"]!, hairs["auburn"]!, hairs["dark"]!])
        let style: HairStyle = {
            let t = hairText.lowercased()
            if t.contains("curl") { return .curly }; if t.contains("long") { return .long }; if t.contains("buzz") || t.contains("shaved") { return .buzz }
            if t.contains("bun") { return .bun }; if t.contains("swept") || t.contains("quiff") || t.contains("tousled") { return .swept }
            if t.contains("short") || t.contains("crop") { return .short }
            return r.pick(HairStyle.allCases)
        }()
        let eye = find(eyeColor, eyeColors) ?? r.pick(Array(eyeColors.values).sorted { $0.b > $1.b })
        let w = wardrobe.joined(separator: " ")
        let lw = w.lowercased()
        let colours = cloth.keys.filter { lw.contains($0) && !(($0 == "red") && lw.contains("burgundy")) }
            .sorted { lw.range(of: $0)!.lowerBound < lw.range(of: $1)!.lowerBound }
        let top = colours.first.flatMap { cloth[$0] } ?? r.pick(Array(cloth.values).sorted { $0.r > $1.r })
        let bottom = colours.dropFirst().first.flatMap { cloth[$0] } ?? cloth["denim"]!
        let accent = colours.dropFirst(2).first.flatMap { cloth[$0] }
        let hs = heightCm.map { Double($0) / 178 } ?? (0.94 + r.unit() * 0.1)
        let b = buildText.lowercased().contains("broad") || buildText.lowercased().contains("athletic") ? 1.12 : (buildText.lowercased().contains("slim") ? 0.9 : 1)
        return ActorAppearance(name: name, skin: skin, hair: hairC, hairStyle: style, eyes: eye, top: top, bottom: bottom, accent: accent, heightScale: hs, build: b)
    }
}

/// Per-frame animation state for one performer.
public struct RigState: Sendable {
    public var pose: BodyPose = .stand
    public var phase: Double = 0            // walk/run cycle phase (radians) or breathing
    public var facing: Double = 0           // -1 left … 0 camera … 1 right
    public var headTilt: Double = 0         // radians
    public var headNod: Double = 0          // vertical offset fraction
    public var gaze: Double = 0             // -1 … 1 horizontal eye direction
    public var mouth: MouthPose = .rest
    public var blink: Double = 0
    public var emotion: Emotion = .neutral
    public var gesture: Double = 0          // 0…1 arm lift while talking
    public var light = RGB(1, 1, 1)
    public init() {}
}

public enum ActorRig {
    /// Draws a performer with feet at (x, ground) and full height `h` pixels, in the canvas' current transform.
    public static func draw(_ ap: ActorAppearance, state s: RigState, x: Double, ground: Double, height h0: Double, on cv: inout Canvas) {
        let h = h0 * ap.heightScale
        let L = s.light
        let skin = ap.skin.tinted(L), hair = ap.hair.tinted(L), top = ap.top.tinted(L), bottom = ap.bottom.tinted(L)
        let shade: Float = 0.78
        let dir = s.facing >= 0 ? 1.0 : -1.0
        let bw = ap.build
        var bob = 0.0, lean = 0.0
        var hipY = ground - 0.48 * h
        var legs: [(Point2, Point2, Point2)] = []   // hip, knee, foot
        var arms: [(Point2, Point2, Point2)] = []   // shoulder, elbow, hand
        let shoulderY0 = ground - 0.80 * h
        let hipHalf = 0.06 * h * bw, shHalf = 0.105 * h * bw
        func leg(_ side: Double, thigh: Double, knee: Double, hipY: Double) -> (Point2, Point2, Point2) {
            let hip = Point2(x + side * hipHalf * 0.6, hipY)
            let kneeP = Point2(hip.x + sin(thigh) * 0.25 * h, hip.y + cos(thigh) * 0.25 * h)
            let a2 = thigh - knee
            return (hip, kneeP, Point2(kneeP.x + sin(a2) * 0.24 * h, kneeP.y + cos(a2) * 0.24 * h))
        }
        switch s.pose {
        case .walk, .run:
            let amp = s.pose == .run ? 0.75 : 0.42
            bob = abs(sin(s.phase)) * (s.pose == .run ? 0.03 : 0.012) * h
            lean = s.pose == .run ? 0.12 * dir : 0.03 * dir
            hipY -= bob
            for (side, ph) in [(-1.0, 0.0), (1.0, Double.pi)] {
                let th = amp * sin(s.phase + ph) * dir
                let kn = max(0, (s.pose == .run ? 1.1 : 0.6) * sin(s.phase + ph + 1.2)) * dir
                legs.append(leg(side, thigh: th, knee: kn, hipY: hipY))
            }
        case .sit:
            hipY = ground - 0.27 * h
            for side in [-1.0, 1.0] {
                let hip = Point2(x + side * hipHalf * 0.6, hipY)
                let kneeP = Point2(hip.x + dir * 0.24 * h, hipY - 0.01 * h)
                legs.append((hip, kneeP, Point2(kneeP.x + dir * 0.02 * h, ground)))
            }
        default:
            let sway = sin(s.phase * 0.5) * 0.004 * h
            for side in [-1.0, 1.0] { legs.append(leg(side, thigh: 0.03 * side + sway / h, knee: 0, hipY: hipY)) }
        }
        let shoulderY = s.pose == .sit ? hipY - 0.32 * h : shoulderY0 - bob + sin(s.phase) * (s.pose == .stand || s.pose == .talk ? 0.003 * h : 0)
        let neckX = x + lean * 0.3 * h
        // Arms
        for (side, ph) in [(-1.0, Double.pi), (1.0, 0.0)] {
            let sh = Point2(neckX + side * shHalf, shoulderY + 0.02 * h)
            var upper = 0.08 * side, lower = 0.1 * side
            switch s.pose {
            case .walk: upper = 0.35 * sin(s.phase + ph) * dir + 0.06 * side; lower = upper + 0.25 * dir
            case .run: upper = 0.8 * sin(s.phase + ph) * dir; lower = upper + 1.4 * dir
            case .talk: if side == dir { upper = (0.25 + 0.5 * s.gesture) * dir; lower = upper + (0.8 + 0.6 * s.gesture) * dir }
            case .wave: if side == dir { upper = 2.6 * dir; lower = 2.9 * dir + 0.35 * sin(s.phase * 3) }
            case .sit: upper = 0.35 * dir; lower = 1.2 * dir
            case .stand: break
            }
            let el = Point2(sh.x + sin(upper) * 0.17 * h, sh.y + cos(upper) * 0.17 * h)
            arms.append((sh, el, Point2(el.x + sin(lower) * 0.16 * h, el.y + cos(lower) * 0.16 * h)))
        }
        let limbW = 0.055 * h * bw, armW = 0.045 * h * bw
        // Back limbs first (darker) for depth
        let backLeg = dir > 0 ? 0 : 1, backArm = dir > 0 ? 0 : 1
        func drawLeg(_ l: (Point2, Point2, Point2), _ k: Float) {
            cv.line(l.0, l.1, width: limbW, bottom.scaled(k)); cv.line(l.1, l.2, width: limbW * 0.9, bottom.scaled(k))
            cv.fill(Canvas.ellipse(l.2.x + dir * 0.025 * h, l.2.y - 0.008 * h, 0.04 * h, 0.017 * h), RGB(0.12, 0.1, 0.1).tinted(L))
        }
        func drawArm(_a: (Point2, Point2, Point2), _ k: Float) {
            cv.line(_a.0, _a.1, width: armW, top.scaled(k)); cv.line(_a.1, _a.2, width: armW * 0.9, top.scaled(k))
            cv.ellipse(_a.2.x, _a.2.y, 0.022 * h, 0.024 * h, skin.scaled(k))
        }
        drawLeg(legs[backLeg], shade); drawLeg(legs[1 - backLeg], 1); drawArm(_a: arms[backArm], shade)
        // Torso
        let torso = [Point2(neckX - shHalf, shoulderY), Point2(neckX + shHalf, shoulderY),
                     Point2(x + hipHalf * 1.05, hipY + 0.02 * h), Point2(x - hipHalf * 1.05, hipY + 0.02 * h)]
        cv.fill(Canvas.roundedRect(x - hipHalf * 1.05, hipY - 0.02 * h, hipHalf * 2.1, 0.06 * h, 0.02 * h), bottom)
        cv.fill(torso, top)
        if let acc = ap.accent { cv.fill([Point2(neckX - shHalf * 0.5, shoulderY), Point2(neckX + shHalf * 0.5, shoulderY),
                                          Point2(neckX + shHalf * 0.25, shoulderY + 0.08 * h), Point2(neckX - shHalf * 0.25, shoulderY + 0.08 * h)], acc.tinted(L)) }
        // Head
        let headY = shoulderY - 0.115 * h - s.headNod * 0.02 * h
        let hx = neckX + lean * 0.1 * h
        cv.line(Point2(neckX, shoulderY + 0.01 * h), Point2(hx, headY + 0.05 * h), width: 0.05 * h, skin.scaled(0.9))
        let saved = cv.transform
        cv.transform = cv.transform.translated(hx, headY).rotated(s.headTilt)
        drawHead(ap, s, h: h, skin: skin, hair: hair, on: &cv)
        cv.transform = saved
        drawArm(_a: arms[1 - backArm], 1)
    }

    static func drawHead(_ ap: ActorAppearance, _ s: RigState, h: Double, skin: RGB, hair: RGB, on cv: inout Canvas) {
        let rx = 0.072 * h, ry = 0.088 * h
        let turn = max(-1, min(1, s.facing)) * 0.28
        let fx = turn * rx                         // feature offset for 3/4 view
        // Hair back layer
        switch ap.hairStyle {
        case .long: cv.fill(Canvas.roundedRect(-rx * 1.12, -ry * 1.05, rx * 2.24, ry * 2.35, rx * 0.9), hair.scaled(0.85))
        case .bun: cv.ellipse(-fx * 0.5, -ry * 1.15, rx * 0.45, rx * 0.4, hair)
        default: break
        }
        // Ears
        cv.ellipse(-rx * 0.98 + fx * 0.6, 0, rx * 0.16, ry * 0.2, skin.scaled(0.92))
        cv.ellipse(rx * 0.98 + fx * 0.6, 0, rx * 0.16, ry * 0.2, skin.scaled(0.92))
        // Face
        cv.ellipse(0, 0, rx, ry, skin)
        cv.ellipse(fx * 0.3, ry * 0.55, rx * 0.7, ry * 0.42, skin.scaled(0.97))   // jaw/cheek mass
        let f = s.emotion.face
        // Eyes
        let eyeY = -ry * 0.08, eyeDX = rx * 0.42
        for side in [-1.0, 1.0] {
            let ex = side * eyeDX + fx
            let open = max(0.05, f.eyes * (1 - s.blink))
            cv.ellipse(ex, eyeY, rx * 0.2, ry * 0.11 * open, RGB(0.97, 0.97, 0.97))
            if open > 0.25 {
                let gx = ex + (s.gaze + turn) * rx * 0.08
                cv.ellipse(gx, eyeY, rx * 0.105, ry * 0.1 * min(1, open), ap.eyes)
                cv.ellipse(gx, eyeY, rx * 0.05, ry * 0.05 * min(1, open), RGB(0.03, 0.03, 0.04))
                cv.ellipse(gx + rx * 0.03, eyeY - ry * 0.03, rx * 0.02, ry * 0.02, RGB(1, 1, 1))
            }
            // Upper lid line
            cv.line(Point2(ex - rx * 0.21, eyeY - ry * 0.1 * open), Point2(ex + rx * 0.21, eyeY - ry * 0.1 * open), width: rx * 0.05, hair.scaled(0.6))
            // Brows: raise + inner-corner angle
            let by = eyeY - ry * (0.26 + 0.12 * f.brow)
            let inner = Point2(ex - side * rx * 0.2, by - ry * 0.06 * f.browAngle), outer = Point2(ex + side * rx * 0.22, by + ry * 0.04 * f.browAngle)
            cv.line(inner, outer, width: rx * 0.1, hair.scaled(0.8))
        }
        // Nose
        cv.line(Point2(fx * 1.1, eyeY + ry * 0.12), Point2(fx * 1.2 + rx * 0.05, ry * 0.28), width: rx * 0.07, skin.scaled(0.82))
        // Mouth
        let m = s.mouth
        let my = ry * 0.52, mw = rx * (0.28 + 0.26 * m.width) * (1 - 0.35 * m.round), mh = ry * (0.02 + 0.30 * m.open)
        let smile = f.smile * ry * 0.06
        if mh < ry * 0.04 {
            cv.fill([Point2(fx - mw, my - smile), Point2(fx, my + smile * 0.3), Point2(fx + mw, my - smile), Point2(fx, my + ry * 0.035 + smile * 0.3)], ap.lipColor)
        } else {
            let lip = ap.lipColor
            var outer: [Point2] = []
            for i in 0..<28 {
                let t = Double(i) / 28 * 2 * .pi
                let yy = sin(t) > 0 ? mh * sin(t) : mh * 0.55 * sin(t)
                outer.append(Point2(fx + mw * cos(t), my + yy - smile * (1 - abs(sin(t))) * 0.8))
            }
            cv.fill(outer, lip)
            let inner = outer.map { Point2(fx + ($0.x - fx) * 0.78, my + ($0.y - my) * 0.72) }
            cv.fill(inner, RGB(0.25, 0.05, 0.07))
            if m.teeth { cv.fill(Canvas.roundedRect(fx - mw * 0.62, my - mh * 0.42, mw * 1.24, mh * 0.3, mh * 0.1), RGB(0.96, 0.95, 0.9)) }
            if m.open > 0.45 { cv.ellipse(fx, my + mh * 0.35, mw * 0.4, mh * 0.18, RGB(0.75, 0.3, 0.35)) }   // tongue
            if m.viseme == .FV { cv.fill(Canvas.roundedRect(fx - mw * 0.5, my - mh * 0.15, mw, mh * 0.35, mh * 0.1), RGB(0.96, 0.95, 0.9)) }
        }
        // Hair front layer
        switch ap.hairStyle {
        case .buzz: cv.fill(Canvas.ellipse(0, -ry * 0.55, rx * 1.0, ry * 0.5).filter { $0.y < -ry * 0.45 } + [Point2(rx, -ry * 0.45), Point2(-rx, -ry * 0.45)], hair, alpha: 0.85)
        case .short, .bun:
            cv.fill(Canvas.ellipse(fx * 0.2, -ry * 0.62, rx * 1.06, ry * 0.52).filter { $0.y < -ry * 0.5 } + [Point2(rx * 1.04, -ry * 0.2), Point2(rx * 0.9, -ry * 0.5), Point2(-rx * 0.9, -ry * 0.5), Point2(-rx * 1.04, -ry * 0.2)], hair)
        case .swept:
            cv.fill(Canvas.ellipse(fx * 0.2, -ry * 0.64, rx * 1.08, ry * 0.56).filter { $0.y < -ry * 0.52 } + [Point2(rx * 1.05, -ry * 0.2), Point2(rx * 0.85, -ry * 0.52), Point2(-rx * 0.5, -ry * 0.6), Point2(-rx * 1.05, -ry * 0.25)], hair)
            cv.fill([Point2(-rx * 0.9, -ry * 0.85), Point2(rx * 0.6, -ry * 1.22), Point2(rx * 1.1, -ry * 0.8), Point2(-rx * 0.1, -ry * 0.62)], hair)
        case .curly:
            for i in 0..<11 { let a = Double.pi + Double(i) / 10 * .pi; cv.ellipse(cos(a) * rx * 0.92, sin(a) * ry * 0.85 - ry * 0.1, rx * 0.28, rx * 0.28, hair) }
        case .long:
            cv.fill(Canvas.ellipse(fx * 0.2, -ry * 0.6, rx * 1.1, ry * 0.58).filter { $0.y < -ry * 0.35 } + [Point2(rx * 1.08, ry * 0.4), Point2(rx * 0.85, -ry * 0.3), Point2(-rx * 0.85, -ry * 0.3), Point2(-rx * 1.08, ry * 0.4)], hair)
        }
    }
}
