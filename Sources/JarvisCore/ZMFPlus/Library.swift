import Foundation

/// ZMF+ — the owner's offline streaming library. Records live under the "zmfplus" scope; media files live in
/// the app sandbox. Nothing here streams from or authenticates with any remote service.
public enum ZMFPlus { public static let scope = "zmfplus" }

public enum TitleKind: String, Codable, CaseIterable, Sendable { case movie, series, short, special, trailer, extra, behindTheScenes }
public enum TitleStatus: String, Codable, Sendable { case upcoming, inProduction, available }

public struct MarkerRange: Codable, Equatable, Sendable { public var start: Double; public var end: Double
    public init(_ s: Double, _ e: Double) { start = s; end = e } }

public struct PlaybackMarkers: Codable, Equatable, Sendable {
    public var intro: MarkerRange?; public var recap: MarkerRange?; public var credits: MarkerRange?
    public init(intro: MarkerRange? = nil, recap: MarkerRange? = nil, credits: MarkerRange? = nil) { self.intro = intro; self.recap = recap; self.credits = credits }
}

/// A verified media file. `verified` is set only after the file was probed and has a playable video stream.
public struct MediaRef: Codable, Equatable, Sendable {
    public var path: String              // relative to the store root, or absolute for owner-linked files
    public var runtime: Double
    public var width: Int
    public var height: Int
    public var hasAudio: Bool
    public var subtitlePath: String?
    public var verified: Bool
    public var verifiedAt: Date?
}

public struct Episode: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var number: Int
    public var title: String
    public var synopsis: String
    public var media: MediaRef?
    public var artworkPath: String?
    public var markers: PlaybackMarkers
    public var isSpecial: Bool
    public var isBonus: Bool
    public init(id: String = newID("ep"), number: Int, title: String, synopsis: String = "", media: MediaRef? = nil, isSpecial: Bool = false, isBonus: Bool = false) {
        self.id = id; self.number = number; self.title = title; self.synopsis = synopsis; self.media = media; self.markers = PlaybackMarkers()
        self.isSpecial = isSpecial; self.isBonus = isBonus
    }
    public var playable: Bool { media?.verified == true }
}

public struct Season: Codable, Equatable, Sendable { public var number: Int; public var title: String; public var episodes: [Episode]
    public init(number: Int, title: String = "", episodes: [Episode] = []) { self.number = number; self.title = title.isEmpty ? "Season \(number)" : title; self.episodes = episodes } }

public struct LibraryTitle: StoredRecord {
    public static let kind = "zmf-title"
    public var id: String
    public var projectID: String { ZMFPlus.scope }
    public var title: String
    public var kind: TitleKind
    public var status: TitleStatus
    public var studioID: String?
    public var collectionIDs: [String]
    public var genres: [String]
    public var synopsis: String
    public var releaseDate: String?
    public var posterPath: String?
    public var landscapePath: String?
    public var thumbnailPath: String?
    public var previewClipPath: String?
    public var media: MediaRef?
    public var markers: PlaybackMarkers
    public var seasons: [Season]
    public var cast: [String]
    public var director: String?
    public var franchise: String?
    public var universeEntryID: String?
    public var trailerTitleID: String?
    public var extraTitleIDs: [String]
    public var relatedTitleIDs: [String]
    public var sourceProjectID: String?
    public var isZMFOriginal: Bool
    public var syntheticMedia: Bool      // generated/animated content is labelled as such in metadata
    public var addedAt: Date
    public init(id: String = newID("ttl"), title: String, kind: TitleKind, status: TitleStatus = .available, studioID: String? = nil,
                collectionIDs: [String] = [], genres: [String] = [], synopsis: String = "", releaseDate: String? = nil, isZMFOriginal: Bool = false) {
        self.id = id; self.title = title; self.kind = kind; self.status = status; self.studioID = studioID; self.collectionIDs = collectionIDs
        self.genres = genres; self.synopsis = synopsis; self.releaseDate = releaseDate; self.markers = PlaybackMarkers(); self.seasons = []
        self.cast = []; self.extraTitleIDs = []; self.relatedTitleIDs = []; self.isZMFOriginal = isZMFOriginal; self.syntheticMedia = false; self.addedAt = Date()
    }
    /// Play is offered only when verified media exists.
    public var playable: Bool { media?.verified == true || seasons.contains { $0.episodes.contains(where: \.playable) } }
    public var runtime: Double? { media?.runtime ?? { let r = seasons.flatMap(\.episodes).compactMap { $0.media?.runtime }; return r.isEmpty ? nil : r.reduce(0, +) }() }
    public var allEpisodes: [Episode] { seasons.sorted { $0.number < $1.number }.flatMap { $0.episodes.sorted { $0.number < $1.number } } }
}

public struct LibraryCollection: Codable, Equatable, Identifiable, Sendable {
    public enum Source: String, Codable, Sendable { case studio, universe, personalCategory, custom }
    public var id: String; public var name: String; public var source: Source; public var motif: StudioTheme.Motif
    public var primaryHex: String; public var accentHex: String; public var backgroundHex: String
    public var disclaimer: String?
    public var matchGenres: [String]
}

public enum CollectionCatalog {
    static let personalNote = "Personal library category for media you own. Not affiliated with or endorsed by the trademark owner."
    public static var builtIn: [LibraryCollection] {
        StudioCatalog.studios.map { LibraryCollection(id: $0.id, name: $0.name, source: .studio, motif: $0.theme.motif, primaryHex: $0.theme.primaryHex,
                                                      accentHex: $0.theme.accentHex, backgroundHex: $0.theme.backgroundHex, disclaimer: nil, matchGenres: []) } + [
            LibraryCollection(id: "sbcu", name: "STORYBOUND CINEMATIC UNIVERSE", source: .universe, motif: .portal, primaryHex: "#5AC8FA", accentHex: "#E0F4FF", backgroundHex: "#030A1A", disclaimer: nil, matchGenres: []),
            LibraryCollection(id: "marvel", name: "Marvel", source: .personalCategory, motif: .lightning, primaryHex: "#E62429", accentHex: "#FFD0D0", backgroundHex: "#150203", disclaimer: personalNote, matchGenres: ["Superhero"]),
            LibraryCollection(id: "disney", name: "Disney", source: .personalCategory, motif: .stars, primaryHex: "#4D8BFF", accentHex: "#DDE8FF", backgroundHex: "#020818", disclaimer: personalNote, matchGenres: ["Family", "Animation"]),
            LibraryCollection(id: "pixar", name: "Pixar", source: .personalCategory, motif: .sunrise, primaryHex: "#9BD0FF", accentHex: "#FFFFFF", backgroundHex: "#0A1420", disclaimer: personalNote, matchGenres: ["Animation"]),
            LibraryCollection(id: "starwars", name: "Star Wars", source: .personalCategory, motif: .stars, primaryHex: "#FFE81F", accentHex: "#FFFFFF", backgroundHex: "#000000", disclaimer: personalNote, matchGenres: ["Space opera"]),
        ]
    }
}

public struct CustomCollection: StoredRecord {
    public static let kind = "zmf-collection"
    public var id: String; public var projectID: String { ZMFPlus.scope }; public var collection: LibraryCollection
    public init(_ c: LibraryCollection) { id = c.id; collection = c }
}

public struct WatchEvent: Codable, Equatable, Sendable { public var titleID: String; public var episodeID: String?; public var at: Date; public var position: Double; public var duration: Double }

public struct ViewerProfile: StoredRecord {
    public static let kind = "zmf-profile"
    public var id: String
    public var projectID: String { ZMFPlus.scope }
    public var name: String
    public var avatarSymbol: String
    public var avatarHex: String
    public var watchlist: [String]
    public var favorites: [String]
    public var history: [WatchEvent]
    public var resume: [String: Double]          // "titleID" or "titleID/episodeID" -> seconds
    public var autoplay: Bool
    public var skipIntroAutomatically: Bool
    public var subtitlesOn: Bool
    public var playbackSpeed: Double
    public init(id: String = newID("pro"), name: String, avatarSymbol: String = "person.crop.circle.fill", avatarHex: String = "#3BA7FF") {
        self.id = id; self.name = name; self.avatarSymbol = avatarSymbol; self.avatarHex = avatarHex; self.watchlist = []; self.favorites = []
        self.history = []; self.resume = [:]; self.autoplay = true; self.skipIntroAutomatically = false; self.subtitlesOn = false; self.playbackSpeed = 1
    }
}

public struct HomeRow: Equatable, Sendable { public var id: String; public var title: String; public var items: [LibraryTitle] }

public enum LibraryError: Error, CustomStringConvertible, Equatable {
    case notPlayable(String), unverifiedMedia(String), noVideo(String)
    public var description: String {
        switch self {
        case .notPlayable(let t): return "\(t) has no verified media yet"
        case .unverifiedMedia(let m): return "media could not be verified: \(m)"
        case .noVideo(let m): return "no playable video stream in \(m)"
        }
    }
}

/// Media probe used to verify files before anything is marked playable: (duration, width, height, hasVideo, hasAudio).
public typealias MediaVerifier = (URL) throws -> (duration: Double, width: Int, height: Int, hasVideo: Bool, hasAudio: Bool)

public final class ZMFLibrary {
    public let store: ProjectStore
    public var verifier: MediaVerifier?
    public init(store: ProjectStore, verifier: MediaVerifier? = nil) { self.store = store; self.verifier = verifier }

    public func titles() throws -> [LibraryTitle] { try store.all(LibraryTitle.self, projectID: ZMFPlus.scope) }
    public func collections() throws -> [LibraryCollection] { CollectionCatalog.builtIn + (try store.all(CustomCollection.self, projectID: ZMFPlus.scope).map(\.collection)) }

    @discardableResult
    public func ensureOwnerProfile(name: String = "Zachary") throws -> ViewerProfile {
        if let p = try store.all(ViewerProfile.self, projectID: ZMFPlus.scope).first(where: { $0.name == name }) { return p }
        let p = ViewerProfile(id: "pro_owner", name: name, avatarSymbol: "star.circle.fill", avatarHex: "#3BA7FF")
        try store.save(p); return p
    }

    /// Probes a file and returns a verified reference, or throws. Never marks unverifiable media as playable.
    public func verify(_ url: URL, relativeTo root: URL? = nil) throws -> MediaRef {
        guard let verifier else { throw LibraryError.unverifiedMedia("no media verifier available") }
        let r = try verifier(url)
        guard r.hasVideo, r.duration > 0.5, r.width > 0 else { throw LibraryError.noVideo(url.lastPathComponent) }
        var path = url.path
        if let root, path.hasPrefix(root.path + "/") { path = String(path.dropFirst(root.path.count + 1)) }
        return MediaRef(path: path, runtime: r.duration, width: r.width, height: r.height, hasAudio: r.hasAudio, subtitlePath: nil, verified: true, verifiedAt: Date())
    }

    public func resolve(_ ref: MediaRef) -> URL { ref.path.hasPrefix("/") ? URL(fileURLWithPath: ref.path) : store.rootDirectory.appendingPathComponent(ref.path) }

    /// Imports a video the owner is authorised to use (copied into the sandbox, never modified).
    public func importMovie(_ url: URL, title: String, kind: TitleKind = .movie, genres: [String] = [], collectionIDs: [String] = [], synopsis: String = "",
                            releaseDate: String? = nil) throws -> LibraryTitle {
        let dir = store.rootDirectory.appendingPathComponent("ZMFPlus/Media", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent("\(newID("med"))-\(url.lastPathComponent)")
        try FileManager.default.copyItem(at: url, to: dest)
        var t = LibraryTitle(title: title, kind: kind, collectionIDs: collectionIDs, genres: genres, synopsis: synopsis, releaseDate: releaseDate)
        do { t.media = try verify(dest, relativeTo: store.rootDirectory) } catch { try? FileManager.default.removeItem(at: dest); throw error }
        try store.save(t); return t
    }

    public func addEpisode(seriesID: String, season: Int, episode: Episode) throws -> LibraryTitle {
        guard var t = try store.fetch(LibraryTitle.self, id: seriesID) else { throw JobError.notFound(seriesID) }
        if let i = t.seasons.firstIndex(where: { $0.number == season }) { t.seasons[i].episodes.append(episode) } else { t.seasons.append(Season(number: season, episodes: [episode])) }
        t.seasons.sort { $0.number < $1.number }
        try store.save(t); return t
    }

    // MARK: Playback state
    public func recordPlayback(profileID: String, titleID: String, episodeID: String? = nil, position: Double, duration: Double, at: Date = Date()) throws {
        guard var p = try store.fetch(ViewerProfile.self, id: profileID) else { throw JobError.notFound(profileID) }
        let key = episodeID.map { "\(titleID)/\($0)" } ?? titleID
        if duration > 0, position / duration > 0.95 { p.resume[key] = nil } else { p.resume[key] = position }
        p.history.append(WatchEvent(titleID: titleID, episodeID: episodeID, at: at, position: position, duration: duration))
        if p.history.count > 500 { p.history.removeFirst(p.history.count - 500) }
        try store.save(p)
    }

    public func resumePosition(profile: ViewerProfile, titleID: String, episodeID: String? = nil) -> Double? { profile.resume[episodeID.map { "\(titleID)/\($0)" } ?? titleID] }

    public func toggleWatchlist(profileID: String, titleID: String) throws -> Bool {
        guard var p = try store.fetch(ViewerProfile.self, id: profileID) else { throw JobError.notFound(profileID) }
        if let i = p.watchlist.firstIndex(of: titleID) { p.watchlist.remove(at: i) } else { p.watchlist.append(titleID) }
        try store.save(p); return p.watchlist.contains(titleID)
    }

    /// Next playable episode after the given one (for autoplay / Next Episode).
    public func nextEpisode(after episodeID: String, in series: LibraryTitle) -> Episode? {
        let eps = series.allEpisodes.filter { !$0.isBonus }
        guard let i = eps.firstIndex(where: { $0.id == episodeID }) else { return nil }
        return eps.dropFirst(i + 1).first { $0.playable }
    }
    public func previousEpisode(before episodeID: String, in series: LibraryTitle) -> Episode? {
        let eps = series.allEpisodes.filter { !$0.isBonus }
        guard let i = eps.firstIndex(where: { $0.id == episodeID }), i > 0 else { return nil }
        return eps[..<i].last { $0.playable }
    }

    // MARK: Browsing
    public func titles(inCollection c: LibraryCollection) throws -> [LibraryTitle] {
        try titles().filter { t in
            guard ![.trailer, .extra, .behindTheScenes].contains(t.kind) else { return false }
            switch c.source {
            case .studio: return t.studioID == c.id || t.collectionIDs.contains(c.id)
            case .universe: return t.universeEntryID != nil || t.collectionIDs.contains(c.id)
            case .personalCategory, .custom: return t.collectionIDs.contains(c.id)
            }
        }.sorted { ($0.releaseDate ?? "") > ($1.releaseDate ?? "") }
    }

    /// Recommendation score from local history only: genre and studio affinity of what the profile watched.
    public func recommendations(for profile: ViewerProfile, limit: Int = 12) throws -> [LibraryTitle] {
        let all = try titles().filter { $0.playable && ![.trailer, .extra].contains($0.kind) }
        let watched = Set(profile.history.map(\.titleID))
        var genre: [String: Double] = [:], studio: [String: Double] = [:]
        for t in all where watched.contains(t.id) { for g in t.genres { genre[g, default: 0] += 1 }; if let s = t.studioID { studio[s, default: 0] += 1 } }
        func score(_ t: LibraryTitle) -> Double {
            var g = 0.0
            for x in t.genres { g += genre[x] ?? 0 }
            let st: Double = t.studioID.flatMap { studio[$0] } ?? 0
            return g + st * 0.7 + (t.isZMFOriginal ? 0.2 : 0)
        }
        let scored: [(LibraryTitle, Double)] = all.filter { !watched.contains($0.id) }.map { ($0, score($0)) }
        let ranked = scored.sorted { a, b in a.1 != b.1 ? a.1 > b.1 : a.0.addedAt > b.0.addedAt }
        return ranked.prefix(limit).map { $0.0 }
    }

    public func homeRows(for profile: ViewerProfile, upcoming: [SlateEntry] = []) throws -> [HomeRow] {
        let all = try titles()
        let main = all.filter { ![.trailer, .extra, .behindTheScenes].contains($0.kind) }
        let playable = main.filter(\.playable)
        func has(_ gs: [String], _ t: LibraryTitle) -> Bool { t.genres.contains { g in gs.contains { g.localizedCaseInsensitiveContains($0) } } }
        let continueIDs = profile.resume.keys.map { String($0.split(separator: "/").first!) }
        let upcomingPlanned: [LibraryTitle] = upcoming.filter { $0.status != .released }.prefix(12).map { s in
            var t = LibraryTitle(id: "upcoming-\(s.id)", title: s.title, kind: s.format == .season || s.format == .seasonPart ? .series : .movie, status: .upcoming,
                                 studioID: s.studioID, genres: [s.genre], synopsis: s.notes, releaseDate: s.targetDate, isZMFOriginal: true)
            t.universeEntryID = s.isStorybound ? "sbe_" + s.id.dropFirst(4) : nil
            return t
        }
        let featured = Array(playable.filter { $0.landscapePath != nil || $0.isZMFOriginal }.sorted { $0.addedAt > $1.addedAt }.prefix(6))
        let continuing: [LibraryTitle] = continueIDs.compactMap { id in playable.first { $0.id == id } }
        let recent = Array(playable.sorted { $0.addedAt > $1.addedAt }.prefix(12))
        let sbcuItems = main.filter { $0.universeEntryID != nil || $0.collectionIDs.contains("sbcu") } + upcomingPlanned.filter { $0.universeEntryID != nil }
        let upcomingItems = main.filter { $0.status != .available } + upcomingPlanned
        let recommended = try recommendations(for: profile)
        let watchlist: [LibraryTitle] = profile.watchlist.compactMap { id in all.first { $0.id == id } }
        var rows: [HomeRow] = []
        rows.append(HomeRow(id: "featured", title: "Featured", items: featured))
        rows.append(HomeRow(id: "continue", title: "Continue Watching", items: continuing))
        rows.append(HomeRow(id: "originals", title: "ZMF+ Originals", items: playable.filter(\.isZMFOriginal)))
        rows.append(HomeRow(id: "recent", title: "Recently Added", items: recent))
        rows.append(HomeRow(id: "sbcu", title: "Storybound Cinematic Universe", items: sbcuItems))
        rows.append(HomeRow(id: "upcoming", title: "Upcoming Releases", items: upcomingItems))
        rows.append(HomeRow(id: "recommended", title: "Recommended for You", items: recommended))
        rows.append(HomeRow(id: "movies", title: "Movies", items: playable.filter { $0.kind == .movie }))
        rows.append(HomeRow(id: "series", title: "Television Series", items: playable.filter { $0.kind == .series }))
        rows.append(HomeRow(id: "holiday", title: "Holiday Favorites", items: playable.filter { has(["Christmas", "Holiday", "Halloween"], $0) }))
        rows.append(HomeRow(id: "superheroes", title: "Superheroes", items: playable.filter { has(["Superhero"], $0) }))
        rows.append(HomeRow(id: "romance", title: "Romance", items: playable.filter { has(["Romance"], $0) }))
        rows.append(HomeRow(id: "fantasy", title: "Fantasy", items: playable.filter { has(["Fantasy", "Myth"], $0) }))
        rows.append(HomeRow(id: "horror", title: "Horror", items: playable.filter { has(["Horror", "Thriller"], $0) }))
        rows.append(HomeRow(id: "shorts", title: "Original Shorts", items: playable.filter { $0.kind == .short && $0.isZMFOriginal }))
        rows.append(HomeRow(id: "bts", title: "Behind the Scenes", items: all.filter { $0.kind == .behindTheScenes && $0.playable }))
        rows.append(HomeRow(id: "features", title: "Cast Interviews & Promotional Features", items: all.filter { $0.kind == .extra && $0.genres.contains("Promotional") && $0.playable }))
        rows.append(HomeRow(id: "extras", title: "Trailers & Extras", items: all.filter { ($0.kind == .trailer || $0.kind == .extra) && $0.playable }))
        rows.append(HomeRow(id: "watchlist", title: "My Watchlist", items: watchlist))
        rows.append(HomeRow(id: "personal", title: "My Personal Productions", items: playable.filter { $0.sourceProjectID != nil }))
        rows = rows.filter { !$0.items.isEmpty || $0.id == "featured" }
        return rows
    }
}
