import Foundation
import SwiftData

/// Awards career XP for real, approved activities. Never touches measured quality.
enum CareerEngine {
    struct Award: Equatable {
        let careerXP: Int
        let skillDeltas: [String: Int]
    }

    /// Pure calculation so it is easy to test. `performed` must be true; casting without performing earns nothing.
    static func computeAward(activity: CareerActivity, category: SceneCategory, performed: Bool, approved: Bool, screenSeconds: Double) -> Award {
        guard performed, approved else { return Award(careerXP: 0, skillDeltas: [:]) }
        let durationBonus = min(2.0, max(0.5, screenSeconds / 60.0))
        let career = Int((Double(activity.baseXP) * durationBonus).rounded())
        var deltas: [String: Int] = [:]
        for (skill, weight) in category.skillWeights {
            deltas[skill] = max(1, Int((Double(activity.baseXP) * 0.6 * weight * durationBonus).rounded()))
        }
        return Award(careerXP: career, skillDeltas: deltas)
    }

    @discardableResult
    static func grant(to actor: DigitalActor, activity: CareerActivity, category: SceneCategory, approved: Bool,
                      screenSeconds: Double, productionTitle: String, context: ModelContext, studio: Studio?) -> Award {
        let award = computeAward(activity: activity, category: category, performed: true, approved: approved, screenSeconds: screenSeconds)
        guard award.careerXP > 0 else { return award }
        let oldLevel = actor.careerLevel
        actor.careerXP += award.careerXP
        var skills = actor.skillXP
        for (k, v) in award.skillDeltas { skills[k, default: 0] += v }
        actor.skillXP = skills
        let event = CareerEvent(title: "\(activity.rawValue): \(category.rawValue)", activity: activity.rawValue,
                                xp: award.careerXP, skillDeltas: award.skillDeltas, productionTitle: productionTitle)
        if actor.careerLevel > oldLevel {
            event.detail = "Level up → \(actor.careerLevel) · \(actor.careerRank.rawValue)"
        }
        event.actor = actor
        context.insert(event)
        studio?.xp += award.careerXP / 4
        return award
    }

    static func strengthsAndWeaknesses(_ actor: DigitalActor) -> (strengths: [SkillDefinition], weaknesses: [SkillDefinition]) {
        let sorted = SkillDefinition.catalogue.sorted { (actor.skillXP[$0.id] ?? 0) > (actor.skillXP[$1.id] ?? 0) }
        return (Array(sorted.prefix(3)), Array(sorted.suffix(3).reversed()))
    }

    static func recommendations(_ actor: DigitalActor) -> [String] {
        let weak = strengthsAndWeaknesses(actor).weaknesses
        var recs = weak.compactMap { s in s.trainingExercises.first.map { "Train \(s.name): \($0) in the Acting Academy." } }
        let covered = Set(actor.voiceSamples.filter { !$0.isSynthetic }.map(\.category))
        if let missing = VoiceCategory.allCases.first(where: { !covered.contains($0.rawValue) }) {
            recs.append("Record a \(missing.rawValue.lowercased()) voice sample in the Voice Laboratory.")
        }
        if actor.references.filter({ $0.approved }).count < 3 {
            recs.append("Approve at least 3 reference images to strengthen identity conditioning.")
        }
        return recs
    }
}

/// Voice portfolio rank describes sample coverage and validated capability, never a % of identity.
enum VoiceProfileRank: String {
    case basic = "Basic Voice Profile"
    case established = "Established Voice Profile"
    case expressive = "Expressive Voice Profile"
    case advanced = "Advanced Performance Profile"
    case professional = "Professional Digital Voice Profile"

    static func rank(for samples: [VoiceSample]) -> VoiceProfileRank {
        let human = samples.filter { !$0.isSynthetic && $0.approved }
        let categories = Set(human.map(\.category)).count
        let minutes = human.reduce(0) { $0 + $1.duration } / 60
        let goodQuality = human.filter { $0.qualityScore >= 0.6 }.count
        switch (categories, minutes, goodQuality) {
        case (8..., 10..., 15...): return .professional
        case (6..., 5..., 8...): return .advanced
        case (4..., 2..., 4...): return .expressive
        case (2..., 0.5..., 1...): return .established
        default: return .basic
        }
    }
}

/// Actor chemistry: historical quality of approved shots that featured both actors.
enum ChemistryEngine {
    struct PairScore: Hashable { let pair: String; let shots: Int; let quality: Double }

    static func pairScores(productions: [Production]) -> [PairScore] {
        var acc: [String: (Int, Double)] = [:]
        for p in productions {
            for shot in p.allShots {
                guard let take = shot.approvedTake, shot.actorNames.count >= 2 else { continue }
                let q = take.quality?.overall ?? 0
                let names = shot.actorNames.sorted()
                for i in 0..<names.count { for j in (i + 1)..<names.count {
                    let key = "\(names[i]) × \(names[j])"
                    let cur = acc[key] ?? (0, 0)
                    acc[key] = (cur.0 + 1, cur.1 + q)
                } }
            }
        }
        return acc.map { PairScore(pair: $0.key, shots: $0.value.0, quality: $0.value.1 / Double(max(1, $0.value.0))) }.sorted { $0.shots > $1.shots }
    }
}
