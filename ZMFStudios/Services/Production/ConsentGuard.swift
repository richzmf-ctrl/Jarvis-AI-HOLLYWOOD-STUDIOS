import Foundation

/// Enforced before any generation, casting, synthesis or export that uses an actor.
enum ConsentGuard {
    enum Use: String { case likeness = "likeness generation", voice = "voice synthesis", export = "export", training = "reference learning" }

    struct Decision { let allowed: Bool; let reason: String }

    static func check(_ actor: DigitalActor, for use: Use) -> Decision {
        guard let c = actor.consent else {
            return actor.isRealPersonLikeness
                ? Decision(allowed: false, reason: "No consent record for a real-person likeness.")
                : Decision(allowed: true, reason: "Fictional actor")
        }
        if c.isRevoked { return Decision(allowed: false, reason: "Consent revoked on \(c.revokedAt!.formatted(date: .abbreviated, time: .omitted)).") }
        switch use {
        case .likeness: return c.likenessAllowed ? .init(allowed: true, reason: "Likeness permitted") : .init(allowed: false, reason: "Likeness use not permitted by \(c.subjectName).")
        case .voice: return c.voiceSynthesisAllowed ? .init(allowed: true, reason: "Voice synthesis permitted") : .init(allowed: false, reason: "Voice synthesis not permitted by \(c.subjectName).")
        case .export: return c.exportAllowed ? .init(allowed: true, reason: "Export permitted") : .init(allowed: false, reason: "Export not permitted by \(c.subjectName).")
        case .training: return c.trainingReferenceAllowed ? .init(allowed: true, reason: "Reference learning permitted") : .init(allowed: false, reason: "Reference learning not permitted.")
        }
    }

    /// Checks every cast actor in a production before export.
    static func blockers(for production: Production, use: Use) -> [String] {
        var out: [String] = production.characters.compactMap { ch in
            guard let a = ch.actor else { return nil }
            let d = check(a, for: use)
            return d.allowed ? nil : "\(a.displayName) as \(ch.name): \(d.reason)"
        }
        if use == .export && production.rightsStatus.isRestricted {
            out.append("Rights: \(production.rightsStatus.rawValue). Record a licence in the Omniverse before exporting or publishing.")
        }
        return out
    }

    /// Revoking consent blocks future use and optionally deletes sensitive source material.
    static func revoke(_ actor: DigitalActor, deleteSourceMedia: Bool) {
        actor.consent?.revokedAt = Date()
        actor.consent?.likenessAllowed = false
        actor.consent?.voiceSynthesisAllowed = false
        actor.consent?.exportAllowed = false
        actor.consent?.trainingReferenceAllowed = false
        if deleteSourceMedia {
            for r in actor.references { MediaStore.delete(r.fileName) }
            for v in actor.voiceSamples where !v.isSynthetic { MediaStore.delete(v.fileName) }
            actor.references.removeAll()
            actor.voiceSamples.removeAll { !$0.isSynthetic }
            MediaStore.delete(actor.headshotFile)
            actor.headshotFile = nil
        }
    }
}

struct ContinuityIssue: Identifiable, Hashable {
    enum Severity: String { case info = "Note", warning = "Warning", error = "Blocker" }
    let id = UUID()
    let severity: Severity
    let location: String
    let message: String
}

/// Rule-based continuity supervisor across scenes, shots and episodes (the production bible).

enum ContinuitySupervisor {
    static func review(production p: Production) -> [ContinuityIssue] {
        var issues: [ContinuityIssue] = []
        let castNames = Set(p.characters.map { $0.name.uppercased() })
        var lastTimeByDay: [Int: Int] = [:]
        var spoken: [String: String] = [:]
        var departed: Set<String> = []
        let order = ["MORNING": 0, "DAY": 1, "AFTERNOON": 2, "EVENING": 3, "DUSK": 3, "NIGHT": 4]

        for ep in p.sortedEpisodes {
            lastTimeByDay = [:]
            for scene in ep.sortedScenes {
                let where_ = "\(ep.code) Sc.\(scene.number)"
                if let t = order.first(where: { scene.timeOfDay.uppercased().contains($0.key) })?.value {
                    if let prev = lastTimeByDay[scene.storyDay], t < prev {
                        issues.append(.init(severity: .warning, location: where_, message: "Time of day goes backwards (\(scene.timeOfDay)) within story day \(scene.storyDay)."))
                    }
                    lastTimeByDay[scene.storyDay] = t
                }
                for name in scene.characterNames where !castNames.isEmpty && !castNames.contains(name.uppercased()) {
                    issues.append(.init(severity: .info, location: where_, message: "\(name) appears but is not in the cast list."))
                }
                for name in scene.characterNames where departed.contains(name.uppercased()) {
                    issues.append(.init(severity: .warning, location: where_, message: "\(name) appears after a scene that describes their death or departure."))
                }
                let low = scene.screenplayText.lowercased()
                for name in castNames where low.contains("\(name.lowercased()) dies") || low.contains("\(name.lowercased()) leaves for good") {
                    departed.insert(name)
                }
                let doc = FountainParser.parse(scene.screenplayText)
                for e in doc.scenes.flatMap(\.elements) {
                    if case .dialogue(let d) = e, d.count > 40 {
                        if let prior = spoken[d] { issues.append(.init(severity: .info, location: where_, message: "Line repeated verbatim from \(prior).")) }
                        else { spoken[d] = where_ }
                    }
                }
                // Wardrobe must not change between adjacent shots of the same scene.
                let shots = scene.sortedShots
                for k in 1..<max(1, shots.count) {
                    let a = shots[k - 1], b = shots[k]
                    for actor in Set(a.actorNames).intersection(b.actorNames) {
                        let wa = wardrobe(of: actor, in: a.wardrobeNote), wb = wardrobe(of: actor, in: b.wardrobeNote)
                        if !wa.isEmpty && !wb.isEmpty && wa != wb {
                            issues.append(.init(severity: .error, location: "\(b.code)", message: "Wardrobe change for \(actor) between adjacent shots."))
                        }
                    }
                }
            }
        }
        for ch in p.characters {
            if let a = ch.actor, !ConsentGuard.check(a, for: .likeness).allowed {
                issues.append(.init(severity: .error, location: ch.name, message: "\(a.displayName) can no longer be used: consent revoked or missing."))
            }
            if ch.actor == nil && ch.role != .background {
                issues.append(.init(severity: .warning, location: ch.name, message: "Role is not cast."))
            }
        }
        return issues
    }

    static func wardrobe(of actor: String, in note: String) -> String {
        note.components(separatedBy: "; ").first(where: { $0.hasPrefix(actor + ":") })?.dropFirst(actor.count + 1).trimmingCharacters(in: .whitespaces) ?? ""
    }
}
