import Foundation

/// Photo Studio. Every output is labelled synthetic in its metadata and caption; photos never claim to document a
/// real event, and real people other than the consenting owner cannot be depicted.
public enum PhotoMode: String, Codable, CaseIterable, Sendable {
    case a = "A · Your photo + digital cast"
    case b = "B · Fully digital cast"
    case c = "C · Your digital double"
    case d = "D · Production still"
    case e = "E · Poster / press portrait"
}

public struct PhotoInstruction: Equatable, Sendable {
    public var count: Int
    public var pose: BodyPose
    public var emotion: Emotion
    public var ownerPlacement: Double?     // 0…1 across the frame
    public var set: SetStyle
    public var snow: Bool
    public var warnings: [String]

    static let numbers = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "pair": 2, "duo": 2, "trio": 3, "couple": 2]

    public static func parse(_ text: String, defaultCount: Int = 2) -> PhotoInstruction {
        let t = text.lowercased()
        let words = t.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        var count = defaultCount
        for (i, w) in words.enumerated() {
            if let n = Int(w), (1...8).contains(n), i + 1 < words.count, ["people", "characters", "actors", "friends", "of", "person"].contains(words[i + 1]) { count = n; break }
            if let n = numbers[w] { count = n; break }
        }
        if t.contains("alone") || t.contains("solo") || t.contains("portrait of") { count = 1 }
        let pose: BodyPose = t.contains("wav") ? .wave : t.contains("sit") || t.contains("seated") ? .sit : t.contains("run") ? .run : t.contains("walk") ? .walk : .stand
        let emo: [(String, Emotion)] = [("happy", .happy), ("smil", .happy), ("laugh", .happy), ("joy", .happy), ("sad", .sad), ("cry", .sad), ("angry", .angry), ("furious", .angry),
                                       ("surpris", .surprised), ("shock", .surprised), ("tender", .tender), ("loving", .tender), ("romantic", .tender), ("nervous", .nervous),
                                       ("anxious", .nervous), ("determined", .determined), ("heroic", .determined), ("serious", .determined)]
        let emotion = emo.first { t.contains($0.0) }?.1 ?? .neutral
        var placement: Double?
        if t.contains("me in the middle") || t.contains("me in the center") || t.contains("me in the centre") || t.contains("center") || t.contains("middle") { placement = 0.5 }
        if t.contains("me on the left") || t.contains("on the left") { placement = 0.22 }
        if t.contains("me on the right") || t.contains("on the right") { placement = 0.78 }
        let sets: [(String, SetStyle)] = [("pool", .poolDeck), ("snow", .snowyCampus), ("campus", .snowyCampus), ("dorm", .dormRoom), ("living room", .livingRoom), ("forest", .forest),
                                          ("woods", .forest), ("city", .cityNight), ("night", .cityNight), ("north pole", .northPole), ("santa", .northPole), ("stage", .stage), ("premiere", .stage)]
        let set = sets.first { t.contains($0.0) }?.1 ?? .studio
        var warnings: [String] = []
        for phrase in ["at the real", "actual event", "really met", "with the real", "documented", "proof that"] where t.contains(phrase) {
            warnings.append("Photos are synthetic and cannot document real events; the image will be labelled AI-generated.")
            break
        }
        return PhotoInstruction(count: max(1, min(8, count)), pose: pose, emotion: emotion, ownerPlacement: placement, set: set,
                                snow: t.contains("snow") || set == .northPole, warnings: warnings)
    }
}

public struct PromoPhoto: StoredRecord {
    public static let kind = "photo"
    public var id: String
    public var projectID: String
    public var mode: PhotoMode
    public var instruction: String
    public var assetID: String?
    public var width: Int, height: Int
    public var people: [String]
    public var synthetic: Bool                 // always true
    public var depictsRealEvent: Bool          // always false
    public var disclosure: String
    public var createdAt: Date
}

public struct PhotoCastMember: Sendable {
    public var appearance: ActorAppearance
    public var isOwner: Bool
    public init(appearance: ActorAppearance, isOwner: Bool = false) { self.appearance = appearance; self.isOwner = isOwner }
}

public enum PhotoComposer {
    public static let disclosure = "AI-generated promotional image (synthetic). Not a photograph of a real event."

    public enum PhotoError: Error, CustomStringConvertible {
        case realPersonWithoutConsent(String), needsOwnerPhoto
        public var description: String {
            switch self {
            case .realPersonWithoutConsent(let n): return "\(n) is a real person who has not consented; only the owner and consenting network actors can be depicted."
            case .needsOwnerPhoto: return "Mode A needs your photo with a clean background (or a matte)."
            }
        }
    }

    /// Renders the photo. In mode A the owner's photo (with matte) is look-matched to the set and composited in the
    /// owner's slot with a contact shadow; in other modes all people are digital performers.
    public static func render(mode: PhotoMode, instruction text: String, cast: [PhotoCastMember], width: Int = 1600, height: Int = 1000,
                              ownerPhoto: (RGBAImage, Matte)? = nil, realPeopleMentioned: [String] = [], consented: Set<String> = []) throws -> (RGBAImage, PhotoInstruction) {
        for n in realPeopleMentioned where !consented.contains(n) { throw PhotoError.realPersonWithoutConsent(n) }
        if mode == .a && ownerPhoto == nil { throw PhotoError.needsOwnerPhoto }
        let ins = PhotoInstruction.parse(text, defaultCount: max(1, cast.count))
        var members = Array(cast.prefix(ins.count))
        if members.count < ins.count {   // fill with generated extras
            var rng = SplitMix64(seed: UInt64(abs(text.hashValue % 10_000)) + 7)
            let skins = ["fair", "olive", "tan", "brown", "dark brown"], hairs = ["black", "brown", "blonde", "red", "auburn"], tops = ["red", "navy", "green", "white", "purple", "gold"]
            while members.count < ins.count {
                let i = members.count
                let skin: String = rng.pick(skins)
                let hairColour: String = rng.pick(hairs)
                let cut: String = rng.pick(["short", "long", "curly"])
                let top: String = rng.pick(tops)
                let ap = ActorAppearance.from(name: "Extra \(i)", appearance: skin, hair: "\(hairColour) \(cut)", wardrobe: ["\(top) jacket"])
                members.append(PhotoCastMember(appearance: ap))
            }
        }
        // Owner slot
        var order = members.indices.map { $0 }
        if let place = ins.ownerPlacement, let oi = members.firstIndex(where: \.isOwner) {
            let slot = min(members.count - 1, max(0, Int((place * Double(members.count)).rounded(.down))))
            order.removeAll { $0 == oi }; order.insert(oi, at: slot)
        }
        let n = Double(order.count)
        let performers = order.enumerated().map { k, mi -> PerformerSpec in
            let x = n == 1 ? 0.5 : 0.18 + 0.64 * Double(k) / (n - 1)
            let hf = mode == .e ? 0.95 : 0.72
            return PerformerSpec(appearance: members[mi].appearance, x: x, heightFraction: hf * (0.94 + 0.06 * members[mi].appearance.heightScale), facing: (0.5 - x) * 0.4,
                                 basePose: ins.pose, seed: UInt64(k + 3), heldEmotion: ins.emotion)
        }
        let light: RGB = ins.set == .cityNight ? RGB(0.85, 0.85, 1.0) : (ins.set == .poolDeck ? RGB(1.05, 1.0, 0.92) : RGB(1, 1, 1))
        let spec = AnimatedSceneSpec(width: width, height: height, fps: 24, set: ins.set, light: light, snow: ins.snow, performers: performers, lines: [],
                                     tail: 1, autoCamera: false)
        var img = SceneAnimator(spec).renderFrame(12)
        if mode == .a, let (photo, matte) = ownerPhoto, let oi = members.firstIndex(where: \.isOwner) ?? Optional(0),
           let k = order.firstIndex(of: oi) {
            let x = performers[k].x
            // Cover the digital stand-in in that slot by compositing the owner over it at matching scale.
            let targetH = Double(height) * performers[k].heightFraction * 0.98
            let scale = targetH / Double(photo.height)
            let matched = Compositor.matchLook(foreground: photo, foregroundMatte: matte, plate: img, strength: 0.55)
            let px = Int(x * Double(width) - Double(photo.width) * scale / 2), py = Int(Double(height) * 0.93 - targetH)
            img = Compositor.composite(foreground: matched, matte: matte, plate: img, placement: .init(x: px, y: py, scale: scale))
        }
        // Visible disclosure mark, bottom-right.
        let mark = "AI-GENERATED"
        PixelFont.draw(mark, into: &img, x: width - PixelFont.width(mark, scale: 2) - 12, y: height - 24, scale: 2, color: RGB(0.9, 0.9, 0.9))
        return (img, ins)
    }

    public static func record(projectID: String, mode: PhotoMode, instruction: String, assetID: String?, width: Int, height: Int, people: [String]) -> PromoPhoto {
        PromoPhoto(id: newID("pho"), projectID: projectID, mode: mode, instruction: instruction, assetID: assetID, width: width, height: height, people: people,
                   synthetic: true, depictsRealEvent: false, disclosure: disclosure, createdAt: Date())
    }
}
