import Foundation
import SwiftData

/// The first demonstration production. All story content here is ORIGINAL placeholder material written for ZMF;
/// it does not reproduce or describe any existing book. Import your own source book to adapt it.
enum DemoContent {
    static let title = "Synchronised Motion"

    @MainActor
    static func installSynchronisedMotion(context: ModelContext) -> Production {
        if let existing = try? context.fetch(FetchDescriptor<Production>(predicate: #Predicate { $0.isDemo })).first {
            return existing
        }
        let beau = placeholderActor(name: "Beau (Placeholder)", hair: "dark wavy brown hair", build: "lean swimmer's build", age: 19...23,
                                    appearance: "warm smile, tanned skin, strong jaw", context: context)
        let oliver = placeholderActor(name: "Oliver (Placeholder)", hair: "tousled blond hair", build: "athletic swimmer's build", age: 19...23,
                                      appearance: "light eyes, fair skin, focused expression", context: context)

        let p = Production(title: title, format: .series)
        p.isDemo = true
        p.genres = ["Sports", "Romance", "Drama"]
        p.logline = "Two rival college swimmers are forced into the same relay — and discover the hardest thing to synchronise is the heart."
        p.synopsis = "ZMF demonstration content (original). Replace with your imported source book for a faithful adaptation."
        p.storyPrompt = "Live-action sports romance drama set in a competitive college swimming program. Beau is a gifted, easy-going sprinter; Oliver is a disciplined, guarded distance swimmer. A coach's decision pairs them in the medley relay. Training sessions, poolside conversations, starting blocks, race days and a growing connection neither expected."
        p.episodeCount = 6
        p.targetMinutes = 30
        p.trailerSeconds = 60
        p.aspectRatio = AspectRatioOption.scope.rawValue
        p.adaptationMode = AdaptationMode.original.rawValue
        p.worldName = "Westbrook University Aquatics"
        p.universeName = "ZMF Sports Universe"
        context.insert(p)

        for (name, role, summary, actor) in [("BEAU", RoleType.lead, "Gifted sprinter, charming, hides how much he cares.", beau),
                                             ("OLIVER", RoleType.lead, "Disciplined distance swimmer, guarded, carrying family pressure.", oliver)] {
            let ch = StoryCharacter(name: name, role: role, summary: summary)
            ch.ageRange = "19-23"
            ch.requiredSkills = ["movement", "romantic", "chemistry", "drama", "presence"]
            ch.isPlaceholder = true
            ch.production = p
            ch.actor = actor
            context.insert(ch)
        }
        for (name, role, summary) in [("COACH HARRIS", RoleType.supporting, "Demanding head coach."), ("MAYA", RoleType.supporting, "Team captain, Beau's best friend."),
                                      ("TEAMMATES", RoleType.background, "Swim team, spectators.")] {
            let ch = StoryCharacter(name: name, role: role, summary: summary)
            ch.production = p
            context.insert(ch)
        }

        let world = World(name: p.worldName)
        world.era = "Present day"
        world.palette = "Aqua blues, white tile, red-and-white lane ropes, warm skin tones"
        world.geography = "Indoor 50 m aquatic centre beside a red-brick college campus"
        context.insert(world)
        for (n, interior, d) in [("Aquatic Centre — Pool Deck", true, "50 m pool, 8 lanes, skylights, bleachers on the left, red brick walls"),
                                 ("Aquatic Centre — Starting Blocks", true, "Lane 4 and 5 blocks, flags overhead, timing board"),
                                 ("Aquatic Centre — Underwater", true, "Black lane lines, bubbles, caustic light"),
                                 ("Locker Room", true, "Benches, lockers, fluorescent and warm practicals"),
                                 ("College Campus — Quad", false, "Red-brick buildings, autumn trees"),
                                 ("Dorm Room", true, "Two beds, string lights, desk"),
                                 ("Coffee Shop", true, "Warm wood, rain on windows")] {
            let loc = LocationItem(name: n, interior: interior, details: d)
            loc.world = world
            context.insert(loc)
        }
        for (ch, preset, items) in [("BEAU", "Swimming", ("", "navy jammers", "", "team parka (white/navy)", "goggles on forehead")),
                                    ("OLIVER", "Swimming", ("", "black jammers", "", "white team zip jacket", "silver cap")),
                                    ("BEAU", "Casual", ("grey hoodie", "jeans", "white sneakers", "", "")),
                                    ("OLIVER", "Casual", ("black crewneck", "chinos", "boots", "navy coat", "watch"))] {
            let w = WardrobeItem(name: "\(ch.capitalized) — \(preset)", preset: preset)
            w.shirt = items.0; w.pants = items.1; w.shoes = items.2; w.jacket = items.3; w.accessories = items.4
            w.characterName = ch
            w.productionTitle = p.title
            w.storyDay = preset == "Swimming" ? 1 : 2
            context.insert(w)
        }
        try? context.save()
        return p
    }

    @MainActor
    static func placeholderActor(name: String, hair: String, build: String, age: ClosedRange<Int>, appearance: String, context: ModelContext) -> DigitalActor {
        let a = DigitalActor(fullName: name, stageName: name, mode: .original)
        a.hair = hair
        a.build = build
        a.appearance = appearance
        a.playingAgeLow = age.lowerBound
        a.playingAgeHigh = age.upperBound
        a.specialtyGenres = ["Sports", "Romance", "Drama"]
        a.biography = "Editable placeholder. Replace with your own imported digital actor in the Talent Agency."
        a.personality = "Placeholder"
        let c = ConsentRecord(subjectName: name, grantedBy: "Fictional", isFictional: true)
        c.actor = a
        context.insert(a)
        context.insert(c)
        return a
    }
}
