import Foundation

public enum ArtworkKind: String, Codable, CaseIterable, Sendable {
    case announcement, teaser, official, character, landscape, portraitThumbnail, episodeThumbnail, releaseDay, castAnnouncement, endCredits
    public var size: (Int, Int) {
        switch self {
        case .landscape: return (1920, 1080); case .episodeThumbnail: return (1280, 720); case .endCredits: return (1920, 1080)
        case .portraitThumbnail: return (600, 900); default: return (1200, 1800)
        }
    }
}

/// One line of typeset text on artwork. Coordinates are fractions of the canvas.
public struct TextItem: Codable, Equatable, Sendable {
    public var text: String; public var x: Double; public var y: Double; public var size: Double; public var hex: String; public var bold: Bool; public var tracking: Double
    public init(_ text: String, x: Double = 0.5, y: Double, size: Double, hex: String = "#FFFFFF", bold: Bool = true, tracking: Double = 0) {
        self.text = text; self.x = x; self.y = y; self.size = size; self.hex = hex; self.bold = bold; self.tracking = tracking
    }
}

public struct ArtworkSpec: Sendable {
    public var kind: ArtworkKind
    public var title: String
    public var tagline: String
    public var studio: Studio?
    public var releaseDate: String?
    public var billing: [String]
    public var characterName: String?
    public var still: RGBAImage?            // a real frame from the production, or a generated image
    public var performers: [ActorAppearance]
    public var seed: UInt64
    public init(kind: ArtworkKind, title: String, tagline: String = "", studio: Studio? = nil, releaseDate: String? = nil, billing: [String] = [],
                characterName: String? = nil, still: RGBAImage? = nil, performers: [ActorAppearance] = [], seed: UInt64 = 1) {
        self.kind = kind; self.title = title; self.tagline = tagline; self.studio = studio; self.releaseDate = releaseDate; self.billing = billing
        self.characterName = characterName; self.still = still; self.performers = performers; self.seed = seed
    }
}

/// Composes key art (image layers) and the text layout. Platform typesetters (Core Text on iPhone, ffmpeg
/// drawtext on the companion) render the text so the final file has real typography.
public enum ArtworkComposer {
    public static func art(_ s: ArtworkSpec, scale: Double = 1) -> RGBAImage {
        let (W0, H0) = s.kind.size
        let W = Int(Double(W0) * scale), H = Int(Double(H0) * scale)
        let theme = s.studio?.theme ?? StudioTheme(primaryHex: "#3BA7FF", accentHex: "#BFE3FF", backgroundHex: "#020612", motif: .stars)
        var cv = Canvas(width: W, height: H)
        cv.verticalGradient(RGB(hex: theme.backgroundHex).scaled(1.6), RGB(hex: theme.backgroundHex).scaled(0.6))
        let Wd = Double(W), Hd = Double(H)
        if let still = s.still {
            // Cover-fit the still into the upper 72 % (posters) or the full frame (landscape).
            let areaH = s.kind == .landscape || s.kind == .episodeThumbnail || s.kind == .endCredits ? Hd : Hd * 0.72
            let k = max(Wd / Double(still.width), areaH / Double(still.height))
            let dw = Int(Double(still.width) * k), dh = Int(Double(still.height) * k)
            cv.draw(still, scaleTo: dw, dh, at: (W - dw) / 2, Int(areaH) - dh)
        } else if !s.performers.isEmpty {
            let n = s.performers.count
            for (i, ap) in s.performers.enumerated() {
                var st = RigState(); st.emotion = i == 0 ? .determined : .happy; st.facing = n == 1 ? 0 : (i < n / 2 ? 0.5 : -0.5)
                let x = Wd * (Double(i) + 1) / Double(n + 1)
                ActorRig.draw(ap, state: st, x: x, ground: Hd * (s.kind == .landscape ? 1.05 : 0.86), height: Hd * (s.kind == .landscape ? 0.95 : 0.7), on: &cv)
            }
        }
        // Motif particles for the studio identity.
        var r = SplitMix64(seed: s.seed)
        let accent = RGB(hex: theme.accentHex), primary = RGB(hex: theme.primaryHex)
        for _ in 0..<(W * H / 9000) {
            let x = r.unit() * Wd, y = r.unit() * Hd * 0.8, sz = (1 + r.unit() * 3) * scale * 2
            switch theme.motif {
            case .snow: cv.ellipse(x, y, sz, sz, RGB(1, 1, 1), alpha: 0.75)
            case .hearts: cv.ellipse(x, y, sz, sz * 0.9, primary, alpha: 0.35)
            case .lightning: if r.chance(0.04) { cv.line(Point2(x, y), Point2(x + sz * 8, y + sz * 20), width: sz * 0.6, accent, alpha: 0.7) }
            default: cv.ellipse(x, y, sz * 0.6, sz * 0.6, accent, alpha: Float(0.3 + r.unit() * 0.5))
            }
        }
        // Bottom fade for the title block and a light glow.
        for y in Int(Hd * 0.55)..<H {
            let t = Float(y - Int(Hd * 0.55)) / Float(max(1, H - Int(Hd * 0.55)))
            for x in 0..<W { let i = cv.image.index(x, y); for c in 0..<3 { cv.image.pixels[i + c] *= (1 - 0.85 * t) } }
        }
        cv.ellipse(Wd * 0.5, Hd * 0.08, Wd * 0.6, Hd * 0.1, primary, alpha: 0.12)
        return cv.image
    }

    public static func layout(_ s: ArtworkSpec) -> [TextItem] {
        let studioName = s.studio?.name ?? "ZMF HOLLYWOOD STUDIOS"
        let accent = s.studio?.theme.accentHex ?? "#BFE3FF"
        let date = s.releaseDate.map(prettyDate) ?? "COMING SOON"
        switch s.kind {
        case .teaser: return [TextItem(s.title.uppercased(), y: 0.80, size: 0.065, tracking: 2), TextItem(s.tagline, y: 0.87, size: 0.024, hex: accent, bold: false),
                              TextItem(date.uppercased(), y: 0.93, size: 0.026, hex: accent)]
        case .announcement: return [TextItem(studioName, y: 0.12, size: 0.026, hex: accent), TextItem("NOW IN PRODUCTION", y: 0.72, size: 0.03, hex: accent),
                                    TextItem(s.title.uppercased(), y: 0.80, size: 0.06), TextItem(date.uppercased(), y: 0.9, size: 0.026, hex: accent)]
        case .official, .releaseDay:
            var items = [TextItem(s.tagline, y: 0.06, size: 0.022, hex: accent, bold: false), TextItem(s.title.uppercased(), y: 0.80, size: 0.068, tracking: 1)]
            if !s.billing.isEmpty { items.append(TextItem(s.billing.joined(separator: "   "), y: 0.875, size: 0.016, hex: "#DDDDDD", bold: false)) }
            items.append(TextItem("\(studioName)   •   \(s.kind == .releaseDay ? "NOW STREAMING ON ZMF+" : date.uppercased())", y: 0.935, size: 0.018, hex: accent))
            return items
        case .character, .castAnnouncement:
            return [TextItem((s.characterName ?? "").uppercased(), y: 0.78, size: 0.06), TextItem(s.title.uppercased(), y: 0.86, size: 0.028, hex: accent),
                    TextItem(s.kind == .castAnnouncement ? "JOINS THE CAST" : date.uppercased(), y: 0.92, size: 0.022, hex: "#DDDDDD")]
        case .landscape: return [TextItem(s.title.uppercased(), x: 0.06, y: 0.72, size: 0.085), TextItem(s.tagline, x: 0.06, y: 0.82, size: 0.03, hex: accent, bold: false),
                                 TextItem(studioName, x: 0.06, y: 0.9, size: 0.026, hex: "#DDDDDD")]
        case .portraitThumbnail: return [TextItem(s.title.uppercased(), y: 0.84, size: 0.07), TextItem("ZMF+", y: 0.94, size: 0.035, hex: accent)]
        case .episodeThumbnail: return [TextItem(s.title, x: 0.05, y: 0.86, size: 0.06)]
        case .endCredits: return [TextItem(s.title.uppercased(), y: 0.3, size: 0.07)] + s.billing.enumerated().map { TextItem($0.element, y: 0.45 + Double($0.offset) * 0.05, size: 0.03, hex: "#DDDDDD", bold: false) }
            + [TextItem("A \(studioName) PRODUCTION", y: 0.9, size: 0.025, hex: accent)]
        }
    }

    public static func prettyDate(_ iso: String) -> String {
        let p = iso.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return iso }
        let m = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"][max(0, min(11, p[1] - 1))]
        return "\(m) \(p[2]), \(p[0])"
    }
}

/// Builds a trailer edit from real footage: title cards, excerpts, music bed.
public enum TrailerPlanner {
    public static func plan(projectID: String, title: String, sourceAssetID: String, sourceDuration: Double, cards: [(assetID: String, duration: Double)],
                            musicAssetID: String?, excerpt: Double = 2.5, frameRate: Double = 24, width: Int = 1280, height: Int = 720) throws -> Timeline {
        let ed = TimelineEditor(Timeline(projectID: projectID, name: "Trailer — \(title)", frameRate: frameRate, width: width, height: height))
        let usable = max(excerpt, sourceDuration * 0.9)       // avoid end credits
        let points = [0.12, 0.3, 0.48, 0.66, 0.8].map { min(usable - excerpt, max(0, $0 * usable)) }
        var cardIndex = 0
        func card() throws { if cardIndex < cards.count { let c = cards[cardIndex]; cardIndex += 1
            _ = try ed.append(Clip(assetID: c.assetID, sourceIn: 0, sourceOut: c.duration, start: 0, transitionIn: cardIndex > 1 ? .init(kind: .fadeThroughBlack, duration: 0.4) : nil, label: "CARD \(cardIndex)"), to: "V1") } }
        try card()
        for (i, p) in points.enumerated() {
            _ = try ed.append(Clip(assetID: sourceAssetID, sourceIn: p, sourceOut: min(sourceDuration, p + excerpt), start: 0, volume: 0.8,
                                   transitionIn: .init(kind: .crossDissolve, duration: 0.3), label: "EXCERPT \(i + 1)"), to: "V1")
            if i == 1 || i == 3 { try card() }
        }
        while cardIndex < cards.count { try card() }
        if let m = musicAssetID { try ed.insert(Clip(assetID: m, sourceIn: 0, sourceOut: ed.timeline.duration, start: 0, volume: 0.55, label: "TRAILER MUSIC"), to: "A2 Music") }
        return ed.timeline
    }
}

public struct StudioNotification: StoredRecord {
    public static let kind = "notification"
    public var id: String; public var projectID: String { "notifications" }
    public var title: String; public var body: String; public var createdAt: Date; public var read: Bool; public var linkTitleID: String?
    public init(title: String, body: String, linkTitleID: String? = nil) { id = newID("ntf"); self.title = title; self.body = body; createdAt = Date(); read = false; self.linkTitleID = linkTitleID }
}

/// Platform hooks for publishing. Every hook produces a real file or throws.
public struct PublishingServices {
    public var verify: MediaVerifier?
    public var still: ((URL, Double) throws -> RGBAImage)?
    public var typeset: ((RGBAImage, [TextItem], URL) throws -> URL)?          // writes a PNG/JPEG with real text
    public var titleCard: (([TextItem], RGBAImage, Double, URL) throws -> URL)?  // writes a short video card
    public var export: ((RenderPackage, URL) throws -> URL)?
    public init() {}
}

/// The automatic production → ZMF+ pipeline (13 checkpointed steps).
public final class PublishPipeline {
    public static let kind = "zmfplus.publish"
    let store: ProjectStore, queue: JobQueue, library: ZMFLibrary
    public var services: PublishingServices
    public init(store: ProjectStore, queue: JobQueue, library: ZMFLibrary, services: PublishingServices) {
        self.store = store; self.queue = queue; self.library = library; self.services = services
        queue.register(kind: Self.kind) { [unowned self] p in self.steps(p) }
    }

    public func publish(projectID: String, video: URL, musicAssetID: String? = nil) throws -> JobRecord {
        try queue.enqueue(projectID: projectID, kind: Self.kind, title: "Publish to ZMF+", params: ["video": video.path, "music": musicAssetID ?? ""])
    }

    func dir(_ p: String) throws -> URL {
        let d = store.rootDirectory.appendingPathComponent("ZMFPlus/\(p)", isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); return d
    }
    func rel(_ u: URL) -> String { u.path.hasPrefix(store.rootDirectory.path + "/") ? String(u.path.dropFirst(store.rootDirectory.path.count + 1)) : u.path }

    func steps(_ params: [String: String]) -> [JobStep] {
        let video = URL(fileURLWithPath: params["video"] ?? "")
        func need<T>(_ x: T?, _ what: String) throws -> T { guard let x else { throw LibraryError.unverifiedMedia("\(what) service unavailable on this device") }; return x }
        return [
            JobStep("1. Validate rendered video") { ctx in
                let r = try need(self.services.verify, "media verification")(video)
                guard r.hasVideo, r.duration > 0.5 else { throw LibraryError.noVideo(video.lastPathComponent) }
                ctx.checkpoint["duration"] = String(r.duration); ctx.checkpoint["size"] = "\(r.width)x\(r.height)"; return .done
            },
            JobStep("2. Validate audio") { ctx in
                let r = try need(self.services.verify, "media verification")(video)
                ctx.checkpoint["audio"] = r.hasAudio ? "yes" : "no"
                if !r.hasAudio { ctx.log("Warning: no audio stream; published as silent media") }
                return .done
            },
            JobStep("3. Check runtime") { ctx in
                let d = Double(ctx.checkpoint["duration"] ?? "0") ?? 0
                let proj = try self.store.fetch(Project.self, id: ctx.job.projectID)
                if let target = proj?.targetRuntimeMinutes, d / 60 < Double(target.lowerBound) {
                    ctx.checkpoint["runtimeNote"] = String(format: "%.1f min — below the %d–%d min target; published as a short/preview edition", d / 60, target.lowerBound, target.upperBound)
                } else { ctx.checkpoint["runtimeNote"] = String(format: "%.1f min", d / 60) }
                ctx.log("Runtime: \(ctx.checkpoint["runtimeNote"]!)"); return .done
            },
            JobStep("4. Generate metadata") { ctx in
                guard let proj = try self.store.fetch(Project.self, id: ctx.job.projectID) else { throw JobError.notFound(ctx.job.projectID) }
                let cast = try self.store.all(CharacterProfile.self, projectID: proj.id).map(\.name)
                ctx.checkpoint["title"] = proj.subtitle.map { "\(proj.title): \($0)" } ?? proj.title
                ctx.checkpoint["synopsis"] = proj.logline; ctx.checkpoint["genre"] = proj.genre; ctx.checkpoint["cast"] = cast.prefix(8).joined(separator: "|")
                return .done
            },
            JobStep("5. Generate official poster") { ctx in
                let p = ctx.job.projectID, d = try self.dir(p)
                if let existing = try self.store.all(MediaAsset.self, projectID: p).first(where: { $0.tags.contains("poster-official") }) {
                    ctx.checkpoint["poster"] = self.rel(try self.store.url(for: existing)); return .done
                }
                let spec = try self.spec(.official, ctx: ctx)
                let out = try need(self.services.typeset, "typesetting")(ArtworkComposer.art(spec, scale: 0.5), ArtworkComposer.layout(spec), d.appendingPathComponent("poster.png"))
                ctx.checkpoint["poster"] = self.rel(out); return .done
            },
            JobStep("6. Generate landscape artwork and thumbnail") { ctx in
                let d = try self.dir(ctx.job.projectID)
                let l = try self.spec(.landscape, ctx: ctx), t = try self.spec(.portraitThumbnail, ctx: ctx)
                ctx.checkpoint["landscape"] = self.rel(try need(self.services.typeset, "typesetting")(ArtworkComposer.art(l, scale: 0.5), ArtworkComposer.layout(l), d.appendingPathComponent("landscape.png")))
                ctx.checkpoint["thumbnail"] = self.rel(try self.services.typeset!(ArtworkComposer.art(t), ArtworkComposer.layout(t), d.appendingPathComponent("thumbnail.png")))
                return .done
            },
            JobStep("7. Generate trailer from actual footage") { ctx in
                let p = ctx.job.projectID, d = try self.dir(p)
                let dur = Double(ctx.checkpoint["duration"] ?? "0") ?? 0
                guard dur >= 6 else { ctx.log("Source shorter than 6 s — trailer skipped"); return .done }
                let src = try self.store.ingestFile(projectID: p, at: video, kind: .render, tags: ["publish-source"])
                var cards: [(String, Double)] = []
                let still = try? self.services.still?(video, dur * 0.4)
                let studio = try self.store.fetch(Project.self, id: p)?.studioID.flatMap { StudioCatalog.studio($0) }
                for (i, items) in [[TextItem("\(studio?.name ?? "ZMF HOLLYWOOD STUDIOS") PRESENTS", y: 0.5, size: 0.05)],
                                   [TextItem((try self.store.fetch(Project.self, id: p)?.logline ?? "").prefix(60).uppercased(), y: 0.5, size: 0.04)],
                                   [TextItem((ctx.checkpoint["title"] ?? "").uppercased(), y: 0.45, size: 0.08), TextItem("ONLY ON ZMF+", y: 0.6, size: 0.035, hex: studio?.theme.accentHex ?? "#BFE3FF")]].enumerated() {
                    let bg = still.map { s -> RGBAImage in var c = Canvas(image: s); c.grade(RGB(0.35, 0.35, 0.4)); return c.image } ?? RGBAImage(width: 640, height: 360)
                    let u = try need(self.services.titleCard, "title cards")(items, bg, 2.2, d.appendingPathComponent("card\(i).mp4"))
                    let a = try self.store.ingestFile(projectID: p, at: u, kind: .render, tags: ["trailer-card"])
                    var aa = a; aa.durationSeconds = 2.2; try self.store.save(aa)
                    cards.append((a.id, 2.2))
                }
                let music = ctx.job.params["music"].flatMap { $0.isEmpty ? nil : $0 }
                let tl = try TrailerPlanner.plan(projectID: p, title: ctx.checkpoint["title"] ?? "", sourceAssetID: src.id, sourceDuration: dur, cards: cards, musicAssetID: music)
                var media: [String: String] = [:]
                for a in try self.store.all(MediaAsset.self, projectID: p) { media[a.id] = try self.store.url(for: a).path }
                let out = try need(self.services.export, "export")(RenderPackage(timeline: tl, settings: ExportSettings(resolution: .p720, codec: .h264, frameRate: 24), media: media, outputName: "trailer"),
                                                                   d.appendingPathComponent("trailer.mp4"))
                let check = try self.services.verify!(out)
                guard check.hasVideo, check.duration > 3 else { throw LibraryError.noVideo("trailer") }
                ctx.checkpoint["trailer"] = self.rel(out); ctx.checkpoint["trailerDuration"] = String(check.duration); return .done
            },
            JobStep("8. Attach extras") { ctx in
                let extras = try self.store.all(MediaAsset.self, projectID: ctx.job.projectID).filter { $0.tags.contains("extra") || $0.tags.contains("behind-the-scenes") }
                ctx.checkpoint["extras"] = extras.map(\.id).joined(separator: "|"); return .done
            },
            JobStep("9. Register under studio") { ctx in
                ctx.checkpoint["studio"] = try self.store.fetch(Project.self, id: ctx.job.projectID)?.studioID ?? ""; return .done
            },
            JobStep("10. Register cinematic-universe placement") { ctx in
                guard let proj = try self.store.fetch(Project.self, id: ctx.job.projectID), let slate = proj.slateEntryID else { return .done }
                if var e = try self.store.all(UniverseEntry.self, projectID: SBCU.scope).first(where: { $0.slateEntryID == slate }) {
                    e.linkedProjectID = proj.id; e.released = true; try self.store.save(e); ctx.checkpoint["universeEntry"] = e.id
                }
                return .done
            },
            JobStep("11. Add to ZMF+") { ctx in
                let p = ctx.job.projectID, d = try self.dir(p)
                let dest = d.appendingPathComponent("feature-" + video.lastPathComponent)
                if !FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.copyItem(at: video, to: dest) }
                let proj = try self.store.fetch(Project.self, id: p)
                var t = try self.library.titles().first { $0.sourceProjectID == p && $0.kind != .trailer } ?? LibraryTitle(title: ctx.checkpoint["title"] ?? "", kind: .movie, isZMFOriginal: true)
                t.kind = [.shortFilm, .trailer].contains(proj?.format ?? .featureFilm) ? .short : (proj?.format == .tvSeries ? .series : .movie)
                t.status = .inProduction; t.studioID = proj?.studioID; t.genres = [ctx.checkpoint["genre"] ?? ""].filter { !$0.isEmpty }
                t.synopsis = ctx.checkpoint["synopsis"] ?? ""; t.releaseDate = proj?.plannedRelease; t.posterPath = ctx.checkpoint["poster"]
                t.landscapePath = ctx.checkpoint["landscape"]; t.thumbnailPath = ctx.checkpoint["thumbnail"]; t.cast = (ctx.checkpoint["cast"] ?? "").split(separator: "|").map(String.init)
                t.sourceProjectID = p; t.universeEntryID = ctx.checkpoint["universeEntry"]; t.syntheticMedia = true
                t.media = MediaRef(path: self.rel(dest), runtime: 0, width: 0, height: 0, hasAudio: false, subtitlePath: nil, verified: false, verifiedAt: nil)
                if t.universeEntryID != nil && !t.collectionIDs.contains("sbcu") { t.collectionIDs.append("sbcu") }
                if let tr = ctx.checkpoint["trailer"] {
                    var trailer = try self.library.titles().first { $0.sourceProjectID == p && $0.kind == .trailer } ?? LibraryTitle(title: "\(t.title) — Official Trailer", kind: .trailer, isZMFOriginal: true)
                    trailer.media = try self.library.verify(self.store.rootDirectory.appendingPathComponent(tr), relativeTo: self.store.rootDirectory)
                    trailer.sourceProjectID = p; trailer.studioID = t.studioID; trailer.syntheticMedia = true; trailer.posterPath = t.landscapePath
                    try self.store.save(trailer); t.trailerTitleID = trailer.id
                }
                try self.store.save(t); ctx.checkpoint["titleID"] = t.id; return .done
            },
            JobStep("12. Verify media and mark playable") { ctx in
                guard let id = ctx.checkpoint["titleID"], var t = try self.store.fetch(LibraryTitle.self, id: id), let m = t.media else { throw JobError.notFound("library title") }
                t.media = try self.library.verify(self.library.resolve(m), relativeTo: self.store.rootDirectory)
                t.status = .available; try self.store.save(t); return .done
            },
            JobStep("13. Notify owner") { ctx in
                let t = try self.store.fetch(LibraryTitle.self, id: ctx.checkpoint["titleID"] ?? "")
                try self.store.save(StudioNotification(title: "Now on ZMF+", body: "\(t?.title ?? "Your production") is ready to watch offline (\(ctx.checkpoint["runtimeNote"] ?? "")).", linkTitleID: t?.id))
                return .done
            },
        ]
    }

    func spec(_ kind: ArtworkKind, ctx: JobContext) throws -> ArtworkSpec {
        let p = try self.store.fetch(Project.self, id: ctx.job.projectID)
        let dur = Double(ctx.checkpoint["duration"] ?? "0") ?? 0
        let still = try? services.still?(URL(fileURLWithPath: ctx.job.params["video"] ?? ""), dur * 0.35)
        let actors = try store.all(DigitalActor.self, projectID: ctx.job.projectID).prefix(3).map {
            ActorAppearance.from(name: $0.actorName, appearance: $0.appearance, hair: $0.hair, eyeColor: $0.eyeColor, wardrobe: $0.wardrobe, heightCm: $0.heightCm, build: $0.bodyProportions) }
        return ArtworkSpec(kind: kind, title: ctx.checkpoint["title"] ?? p?.title ?? "", tagline: p?.logline.split(separator: ".").first.map(String.init) ?? "",
                           studio: p?.studioID.flatMap { StudioCatalog.studio($0) }, releaseDate: p?.plannedRelease,
                           billing: (ctx.checkpoint["cast"] ?? "").split(separator: "|").prefix(4).map { String($0).uppercased() }, still: still, performers: Array(actors), seed: 7)
    }
}
