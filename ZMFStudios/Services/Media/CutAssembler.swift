import Foundation
import UIKit

/// Builds edit timelines from a production. Tracks exactly how much of the cut is genuine live-action footage
/// and how much is rendered on the virtual stage — the two are never conflated.
enum CutAssembler {
    struct Assembly {
        var timeline: Timeline
        var liveActionShots = 0
        var renderedShots = 0
        var previewShots = 0
        var missingShots = 0
        var report: String {
            let total = liveActionShots + renderedShots + previewShots + missingShots
            if total == 0 { return "No shots planned." }
            if previewShots == 0 && missingShots == 0 && renderedShots == 0 { return "COMPLETE: all \(liveActionShots) shots are approved live-action footage." }
            if previewShots == 0 && missingShots == 0 {
                return "COMPLETE (VIRTUAL PRODUCTION): all \(total) shots covered — \(liveActionShots) live-action, \(renderedShots) rendered on the ZMF virtual stage (2.5D performers + generated/CGI sets; not photoreal filmed footage)."
            }
            return "INCOMPLETE: \(liveActionShots) live-action + \(renderedShots) virtual-production of \(total) shots; \(previewShots) motion preview(s), \(missingShots) not yet filmed (slates)."
        }
        var isComplete: Bool { previewShots == 0 && missingShots == 0 && liveActionShots + renderedShots > 0 }
        var isCompleteLiveAction: Bool { isComplete && renderedShots == 0 }
    }

    /// The take a cut uses for a shot: approved take first, then the newest virtual-production render.
    static func coverage(for shot: Shot) -> Take? {
        if let t = shot.approvedTake, t.kind.coversShot { return t }
        return shot.takes.filter { $0.kind == .virtualProduction }.max { $0.number < $1.number }
    }

    @MainActor
    static func assemble(production p: Production, episode: Episode?, includeSlates: Bool = true) async throws -> Assembly {
        var tl = Timeline()
        tl.aspect = p.aspectRatio
        var a = Assembly(timeline: tl)
        let size = p.aspect.renderSize(height: 720)
        func card(_ lines: [String], _ sub: String? = nil, _ secs: Double) async throws {
            let url = try await TitleRenderer.renderCard(.init(lines: lines, subtitle: sub, seconds: secs), size: size)
            a.timeline.clips.append(TimelineClip(file: url.path, isAbsolute: true, duration: secs, label: lines.first ?? "Title", kind: "Title"))
        }
        try await card(["ZMF Hollywood Studios"], "presents", 3)
        let episodes = episode.map { [$0] } ?? p.sortedEpisodes
        for ep in episodes {
            if p.productionFormat == .series {
                try await card([p.title, ep.title], ep.code, 4)
            } else {
                try await card([p.title], p.logline.isEmpty ? nil : p.logline, 4)
            }
            for scene in ep.sortedScenes {
                for shot in scene.sortedShots {
                    if let take = coverage(for: shot) {
                        a.timeline.clips.append(TimelineClip(file: take.mediaFile, sourceStart: take.inPoint,
                                                             duration: take.outPoint > take.inPoint ? take.outPoint - take.inPoint : shot.intendedSeconds,
                                                             label: shot.code, kind: take.mediaKind, subtitle: shot.dialogue.isEmpty ? nil : shot.dialogue))
                        if take.kind.isLiveAction { a.liveActionShots += 1 } else { a.renderedShots += 1 }
                    } else if let take = shot.takes.first(where: { $0.kind == .motionPreview }) {
                        a.timeline.clips.append(TimelineClip(file: take.mediaFile, duration: shot.intendedSeconds, label: shot.code, kind: take.mediaKind, subtitle: shot.dialogue.isEmpty ? nil : shot.dialogue))
                        a.previewShots += 1
                    } else {
                        a.missingShots += 1
                        if includeSlates {
                            try await card(["Shot \(shot.code)", "Not yet filmed"], "\(shot.type.rawValue) · \(scene.heading)", min(2, shot.intendedSeconds))
                        }
                    }
                }
            }
        }
        let cast = p.characters.filter { $0.actor != nil }.map(CharacterBilling.creditLine)
        try await card(["Starring"] + Array(cast.prefix(6)), nil, 5)
        try await card(["Directed by J.A.R.V.I.S.", "Produced by ZMF Hollywood Studios"], "Made entirely on iPhone", 4)
        return a
    }
}

/// Automatic trailer director: picks approved highlights (action/emotional shots first) and intercuts title cards.
enum TrailerDirector {
    static let taglines = ["Every legend begins with a first scene.", "More than a race.", "Coming soon."]

    @MainActor
    static func build(production p: Production, seconds: Int, taglines custom: [String]? = nil) async throws -> CutAssembler.Assembly {
        var tl = Timeline()
        tl.aspect = p.aspectRatio
        tl.grade = ColorGrade.presets[0]
        var a = CutAssembler.Assembly(timeline: tl)
        let size = p.aspect.renderSize(height: 720)
        let lines = custom ?? [p.logline.isEmpty ? taglines[0] : p.logline, taglines[1], taglines[2]]

        let candidates = p.allShots.compactMap { shot -> (Shot, Take)? in
            guard let t = CutAssembler.coverage(for: shot) else { return nil }
            return (shot, t)
        }
        func priority(_ s: Shot) -> Int {
            switch s.type {
            case .tracking, .closeUp, .extremeCloseUp, .reaction: return 0
            case .establishing, .wide: return 1
            default: return 2
            }
        }
        let ranked = candidates.sorted { lhs, rhs in
            let p0 = priority(lhs.0), p1 = priority(rhs.0)
            if p0 != p1 { return p0 < p1 }
            return (lhs.1.quality?.overall ?? 0) > (rhs.1.quality?.overall ?? 0)
        }
        var remaining = Double(seconds) - 3 * Double(lines.count) - 4
        var used = 0
        var lineIndex = 0
        for (shot, take) in ranked where remaining > 1 {
            let d = min(2.2, max(1.2, shot.intendedSeconds / 2), remaining)
            a.timeline.clips.append(TimelineClip(file: take.mediaFile, sourceStart: take.inPoint, duration: d, label: shot.code, kind: take.mediaKind, dipToBlack: used % 3 == 2))
            remaining -= d
            used += 1
            if take.kind.isLiveAction { a.liveActionShots += 1 } else { a.renderedShots += 1 }
            if used % 3 == 0, lineIndex < lines.count - 1 {
                let url = try await TitleRenderer.renderCard(.init(lines: [lines[lineIndex]], seconds: 2.5), size: size)
                a.timeline.clips.append(TimelineClip(file: url.path, isAbsolute: true, duration: 2.5, label: "Tagline", kind: "Title"))
                lineIndex += 1
            }
        }
        if used == 0 {
            // No approved footage: an honest title-only teaser.
            for l in lines {
                let url = try await TitleRenderer.renderCard(.init(lines: [l], seconds: 3), size: size)
                a.timeline.clips.append(TimelineClip(file: url.path, isAbsolute: true, duration: 3, label: "Tagline", kind: "Title"))
            }
            a.missingShots = 1
        }
        let end = try await TitleRenderer.renderCard(.init(lines: [p.title], subtitle: "ZMF+ · \(lines.last ?? "Coming soon")", seconds: 4), size: size)
        a.timeline.clips.append(TimelineClip(file: end.path, isAbsolute: true, duration: 4, label: "End title", kind: "Title"))
        return a
    }
}
