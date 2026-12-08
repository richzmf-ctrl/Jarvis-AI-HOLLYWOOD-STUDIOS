import Foundation

/// Rule-based coverage planner: what to shoot for each scene, who is live vs digital,
/// where the digital co-star stands and where the owner should look.
public struct ShotListGenerator {
    public var ownerCharacters: Set<String>
    public init(ownerCharacters: Set<String>) { self.ownerCharacters = Set(ownerCharacters.map { $0.uppercased() }) }

    public func shots(for scene: SceneRecord, isFirstSceneAtLocation: Bool) -> [ShotPlan] {
        var shots: [ShotPlan] = []
        var letter = UnicodeScalar("A").value
        func next() -> String { defer { letter += 1 }; return String(Character(UnicodeScalar(letter)!)) }
        let live = scene.characters.filter { ownerCharacters.contains($0) }
        let digital = scene.characters.filter { !ownerCharacters.contains($0) }
        let lighting = Self.lightingNote(scene)
        let vfx = scene.vfxNotes

        if isFirstSceneAtLocation || scene.intExt == .exterior {
            shots.append(ShotPlan(projectID: scene.projectID, sceneNumber: scene.number, shot: next(), framing: "ESTABLISHING",
                                  cameraMovement: scene.intExt == .exterior ? "slow push-in" : "static",
                                  lens: "13mm-equiv (ultra wide)", description: "Establish \(scene.location.lowercased()) — \(scene.timeOfDay.lowercased())",
                                  lightingNote: lighting, needsVFX: (scene.intExt == .exterior ? ["virtual set / plate"] : []) + vfx))
        }
        // Master covering the whole scene.
        let markers = digital.enumerated().map { (i, name) -> CoStarMarker in
            let x = digital.count == 1 ? 0.66 : 0.55 + 0.3 * Double(i) / Double(max(1, digital.count - 1))
            return CoStarMarker(character: name, x: x, y: 0.55, heightFraction: 0.62, eyelineX: x, eyelineY: 0.55 - 0.62 * 0.42)
        }
        shots.append(ShotPlan(projectID: scene.projectID, sceneNumber: scene.number, shot: next(), framing: "WS MASTER",
                              cameraMovement: "static (tripod) — required for clean compositing",
                              description: "Full scene master. Owner performs \(live.isEmpty ? "—" : live.joined(separator: ", ")); digital co-stars added in post.",
                              liveActionPerformers: live, digitalPerformers: digital, coStarMarkers: markers,
                              eyelineNote: markers.first.map { "Look at the \($0.character) marker (x \(Int($0.eyelineX*100))%, y \(Int($0.eyelineY*100))%)" } ?? "",
                              lightingNote: lighting, needsVFX: (digital.isEmpty ? [] : ["digital co-star composite"]) + vfx))
        // Singles for each speaking character.
        for name in scene.speakingCharacters {
            let isLive = ownerCharacters.contains(name)
            let offCamera = scene.speakingCharacters.first { $0 != name }
            shots.append(ShotPlan(projectID: scene.projectID, sceneNumber: scene.number, shot: next(), framing: "MCU",
                                  cameraMovement: "static", lens: "48mm-equiv",
                                  description: "\(name) single" + (isLive ? "" : " — fully digital performance"),
                                  liveActionPerformers: isLive ? [name] : [], digitalPerformers: isLive ? [] : [name],
                                  coStarMarkers: [],
                                  eyelineNote: isLive ? (offCamera.map { "Eyeline just camera-right of lens, at \($0)'s eye height (tape mark)" } ?? "") : "",
                                  lightingNote: lighting, needsVFX: isLive ? [] : ["digital actor render"]))
        }
        // Over-the-shoulder for two-handers mixing live and digital performers.
        if live.count == 1 && digital.count >= 1 && scene.dialogueLineCount >= 4 {
            shots.append(ShotPlan(projectID: scene.projectID, sceneNumber: scene.number, shot: next(), framing: "OTS",
                                  cameraMovement: "static", lens: "24mm-equiv",
                                  description: "Over \(digital[0])'s shoulder onto \(live[0]). Practical stand-in shoulder or digital foreground.",
                                  liveActionPerformers: live, digitalPerformers: [digital[0]],
                                  coStarMarkers: [CoStarMarker(character: digital[0], x: 0.18, y: 0.6, heightFraction: 0.9, eyelineX: 0.18, eyelineY: 0.25)],
                                  eyelineNote: "Look at frame-left marker", lightingNote: lighting,
                                  needsVFX: ["foreground digital shoulder or stand-in replacement"]))
        }
        for prop in scene.props.prefix(2) {
            shots.append(ShotPlan(projectID: scene.projectID, sceneNumber: scene.number, shot: next(), framing: "INSERT",
                                  lens: "macro / 77mm-equiv", description: "Insert: \(prop)", lightingNote: lighting))
        }
        return shots
    }

    public func shotList(_ scenes: [SceneRecord]) -> [ShotPlan] {
        var seen = Set<String>()
        return scenes.sorted { $0.number < $1.number }.flatMap { s -> [ShotPlan] in
            let first = !seen.contains(s.location); seen.insert(s.location)
            return shots(for: s, isFirstSceneAtLocation: first)
        }
    }

    static func lightingNote(_ s: SceneRecord) -> String {
        let t = s.timeOfDay.uppercased()
        if t.contains("NIGHT") { return "Night: low-key, practical sources motivated (lamps, Christmas lights). Keep one consistent key direction for compositing." }
        if t.contains("DAWN") || t.contains("DUSK") || t.contains("SUNSET") { return "Golden hour: warm low key-light, note direction for plate matching." }
        if s.intExt == .exterior { return "Day exterior: overcast/soft preferred for clean composites; avoid hard shadows unless plate matches." }
        return "Day interior: window-motivated soft key; record a clean plate (empty frame) for every setup."
    }
}

public struct ShootingDay: Codable, Equatable, Sendable {
    public var day: Int
    public var location: String
    public var timeOfDay: String
    public var sceneNumbers: [Int]
    public var pageEighths: Int
    public var setups: Int
}

/// Stripboard scheduler: groups live-action scenes by location and time of day, caps pages per day.
public struct ProductionScheduler {
    public var maxEighthsPerDay: Int
    public init(maxEighthsPerDay: Int = 40) { self.maxEighthsPerDay = maxEighthsPerDay }

    public func schedule(scenes: [SceneRecord], shots: [ShotPlan]) -> [ShootingDay] {
        let live = scenes.filter { $0.requiresLiveAction }
        let groups = Dictionary(grouping: live) { "\($0.location)|\(Self.bucket($0.timeOfDay))" }
        var days: [ShootingDay] = []
        for key in groups.keys.sorted() {
            let parts = key.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            var current = ShootingDay(day: 0, location: parts[0], timeOfDay: parts[1], sceneNumbers: [], pageEighths: 0, setups: 0)
            for s in groups[key]!.sorted(by: { $0.number < $1.number }) {
                if current.pageEighths + s.pageEighths > maxEighthsPerDay && !current.sceneNumbers.isEmpty {
                    days.append(current)
                    current = ShootingDay(day: 0, location: parts[0], timeOfDay: parts[1], sceneNumbers: [], pageEighths: 0, setups: 0)
                }
                current.sceneNumbers.append(s.number)
                current.pageEighths += s.pageEighths
                current.setups += shots.filter { $0.sceneNumber == s.number && !$0.liveActionPerformers.isEmpty }.count
            }
            if !current.sceneNumbers.isEmpty { days.append(current) }
        }
        for i in days.indices { days[i].day = i + 1 }
        return days
    }

    static func bucket(_ tod: String) -> String {
        let t = tod.uppercased()
        if t.contains("NIGHT") || t.contains("EVENING") { return "NIGHT" }
        if t.contains("DAWN") || t.contains("MORNING") { return "MORNING" }
        if t.contains("DUSK") || t.contains("SUNSET") { return "DUSK" }
        return t.isEmpty ? "DAY" : (t.contains("CONTINUOUS") || t.contains("LATER") ? "DAY" : t)
    }
}

/// Resource and budget estimate. Money budget is zero by design (free, local); this estimates
/// storage, recording time, compute and owner effort. All figures are labelled as estimates.
public struct ResourceEstimate: Codable, Equatable, Sendable {
    public var liveActionScenes: Int
    public var digitalCoStarScenes: Int
    public var fullyDigitalShots: Int
    public var liveSetups: Int
    public var estimatedTakes: Int
    public var recordingStorageGB: Double
    public var workingStorageGB: Double
    public var shootingDays: Int
    public var estimatedScreenMinutes: Double
    public var mode: ProductionMode

    public static func estimate(scenes: [SceneRecord], shots: [ShotPlan], days: [ShootingDay], mode: ProductionMode) -> ResourceEstimate {
        // Average take length ≈ scene length / setups, floor 20 s. GB per minute by mode (iPhone 16 Pro, approx.).
        let gbPerMinute: Double
        switch mode { case .eco: gbPerMinute = 0.13; case .studio: gbPerMinute = 0.4; case .cinematic: gbPerMinute = 6.0 }
        let liveShots = shots.filter { !$0.liveActionPerformers.isEmpty }
        var minutes = 0.0
        for s in scenes where s.requiresLiveAction {
            let setups = max(1, liveShots.filter { $0.sceneNumber == s.number }.count)
            minutes += Double(setups) * 3 * max(20, Double(s.estimatedSeconds)) / 60
        }
        let rec = minutes * gbPerMinute
        return ResourceEstimate(liveActionScenes: scenes.filter { $0.requiresLiveAction }.count,
                                digitalCoStarScenes: scenes.filter { $0.requiresDigitalCoStar }.count,
                                fullyDigitalShots: shots.filter { $0.liveActionPerformers.isEmpty && !$0.digitalPerformers.isEmpty }.count,
                                liveSetups: liveShots.count, estimatedTakes: liveShots.count * 3,
                                recordingStorageGB: (rec * 10).rounded() / 10, workingStorageGB: (rec * 2.5 * 10).rounded() / 10,
                                shootingDays: days.count, estimatedScreenMinutes: Double(scenes.reduce(0) { $0 + $1.estimatedSeconds }) / 60,
                                mode: mode)
    }

    public var markdown: String {
        """
        # Production Budget & Resource Estimate (\(mode.rawValue) mode)

        Monetary budget: **$0** — every tool runs locally on owner hardware; no subscriptions, credits or paid APIs.

        | Resource | Estimate |
        |---|---|
        | Estimated screen time (from page count) | \(String(format: "%.1f", estimatedScreenMinutes)) min |
        | Live-action scenes (owner on camera) | \(liveActionScenes) |
        | Scenes needing digital co-stars | \(digitalCoStarScenes) |
        | Fully digital shots | \(fullyDigitalShots) |
        | Live-action camera setups | \(liveSetups) |
        | Estimated takes (≈3 per setup) | \(estimatedTakes) |
        | Shooting days (stripboard) | \(shootingDays) |
        | Camera-original storage | \(String(format: "%.1f", recordingStorageGB)) GB |
        | Working storage (proxies, mattes, renders) | \(String(format: "%.1f", workingStorageGB)) GB |

        _All figures are estimates derived from page counts and coverage rules, not measurements._
        """
    }
}

/// Continuity and technical quality control.
public struct QualityControl {
    public struct Issue: Codable, Equatable, Sendable {
        public enum Severity: String, Codable, Sendable { case info, warning, blocker }
        public var severity: Severity
        public var scene: Int?
        public var message: String
    }
    public init() {}

    public func run(scenes: [SceneRecord], takes: [Take], assets: [MediaAsset], timeline: Timeline?, actors: [DigitalActor],
                    characters: [CharacterProfile], projectID: String) -> [Issue] {
        var issues: [Issue] = []
        let assetIDs = Set(assets.map { $0.id })
        for s in scenes {
            let t = takes.filter { $0.sceneNumber == s.number }
            if s.requiresLiveAction && t.isEmpty { issues.append(.init(severity: .blocker, scene: s.number, message: "No take recorded for live-action scene")) }
            for take in t where !assetIDs.contains(take.assetID) {
                issues.append(.init(severity: .blocker, scene: s.number, message: "Take \(take.slate) references missing media"))
            }
        }
        // Digital actors: consent and reference coverage.
        for c in characters where c.performer == .digitalActor {
            guard let a = actors.first(where: { $0.id == c.digitalActorID || $0.characterName?.uppercased() == c.name }) else {
                issues.append(.init(severity: .warning, scene: nil, message: "\(c.name) has no digital actor profile")); continue
            }
            if !a.consent.permits(likeness: !a.referenceImageAssetIDs.isEmpty, voice: !a.voiceSampleAssetIDs.isEmpty, projectID: projectID) {
                issues.append(.init(severity: .blocker, scene: nil, message: "\(a.actorName): consent record does not cover this use"))
            }
            if a.referenceImageAssetIDs.isEmpty { issues.append(.init(severity: .warning, scene: nil, message: "\(a.actorName) has no reference images — visual consistency cannot be checked")) }
        }
        // Wardrobe continuity: same character, consecutive scenes on the same story day at the same location.
        let ordered = scenes.sorted { $0.number < $1.number }
        for (a, b) in zip(ordered, ordered.dropFirst()) where a.location == b.location && a.timeOfDay == b.timeOfDay {
            if !a.wardrobeNotes.isEmpty && !b.wardrobeNotes.isEmpty && Set(a.wardrobeNotes).isDisjoint(with: b.wardrobeNotes) {
                issues.append(.init(severity: .warning, scene: b.number, message: "Possible wardrobe discontinuity vs scene \(a.number): \(a.wardrobeNotes) → \(b.wardrobeNotes)"))
            }
        }
        if let tl = timeline {
            for tr in tl.tracks where tr.kind == .video {
                let clips = tr.clips.sorted { $0.start < $1.start }
                if let first = clips.first, first.start > 0.01 { issues.append(.init(severity: .warning, scene: nil, message: "Black gap at the head of \(tr.name)")) }
                for (x, y) in zip(clips, clips.dropFirst()) where y.start - x.end > 1.0 / tl.frameRate {
                    issues.append(.init(severity: .warning, scene: nil, message: "Gap of \(String(format: "%.2f", y.start - x.end)) s on \(tr.name) after \(x.label)"))
                }
            }
            for tr in tl.tracks { for c in tr.clips where c.volume > 1.5 {
                issues.append(.init(severity: .warning, scene: nil, message: "Clip \(c.label) gain \(c.volume)× may clip"))
            } }
        } else {
            issues.append(.init(severity: .info, scene: nil, message: "No timeline assembled yet"))
        }
        return issues
    }
}
