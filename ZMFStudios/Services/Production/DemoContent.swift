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
        let cast = DemoCast.install(context: context)
        let beau = cast["kai"], oliver = cast["theo"], harris = cast["marcus"], maya = cast["imani"]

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
        p.universeName = "Synchronised Motion"
        context.insert(p)

        // Every actor plays a CHARACTER: inside the production only the character name is used.
        for (name, role, summary, actor) in [("BEAU", RoleType.lead, "Gifted sprinter, charming, hides how much he cares.", beau),
                                             ("OLIVER", RoleType.lead, "Disciplined distance swimmer, guarded, carrying family pressure.", oliver),
                                             ("COACH HARRIS", RoleType.supporting, "Demanding head coach.", harris),
                                             ("MAYA", RoleType.supporting, "Team captain, Beau's best friend.", maya),
                                             ("TEAMMATES", RoleType.background, "Swim team, spectators.", nil)] {
            let ch = StoryCharacter(name: name, role: role, summary: summary)
            if role == .lead {
                ch.ageRange = "19-23"
                ch.requiredSkills = ["movement", "romantic", "chemistry", "drama", "presence"]
            }
            ch.production = p
            ch.actor = actor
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
        // Master canon law: register immediately (P-code, U-002, Phase 0).
        OmniverseSeeder.ensureFounded(context)
        return p
    }
}

/// The ten built-in demo actors. All are ORIGINAL fictional people: names, faces and voices belong to no real person.
/// Faces are generated on this iPhone from the bundled image model with each actor's fixed seed + prompt DNA;
/// voices are bundled synthetic reference clips (generated with the Apache-2.0 Kitten TTS model, see docs).
enum DemoCast {
    struct Spec {
        let key: String, name: String, age: ClosedRange<Int>, appearance: String, hair: String, eyes: String, skin: String
        let build: String, height: Int, personality: String, speaking: String, genres: [String], dna: String, seed: Int, bio: String
    }

    static let specs: [Spec] = [
        Spec(key: "kai", name: "Kai Wrenfield", age: 19...24, appearance: "warm easy smile, strong jaw, light freckles", hair: "dark wavy brown hair",
             eyes: "hazel", skin: "sun-tanned olive skin", build: "lean swimmer's build, broad shoulders", height: 188,
             personality: "Charming, impulsive, secretly sensitive", speaking: "Relaxed, quick, teasing", genres: ["Sports", "Romance", "Comedy"],
             dna: "zmf-kai, small scar through left eyebrow", seed: 410_271, bio: "Former junior sprint champion who treats every scene like a race he intends to enjoy."),
        Spec(key: "theo", name: "Theo Ashgrove", age: 20...25, appearance: "focused expression, defined cheekbones", hair: "tousled ash-blond hair",
             eyes: "pale blue", skin: "fair skin", build: "athletic swimmer's build", height: 185,
             personality: "Disciplined, guarded, quietly funny", speaking: "Measured, low, precise", genres: ["Drama", "Romance", "Sports"],
             dna: "zmf-theo, faint dimple on right cheek", seed: 382_904, bio: "A precise, internal performer known for saying everything with a held look."),
        Spec(key: "marcus", name: "Marcus Delacroix-Vale", age: 45...58, appearance: "weathered face, commanding stare, neatly trimmed grey beard", hair: "short salt-and-pepper hair",
             eyes: "dark brown", skin: "deep brown skin", build: "broad, sturdy", height: 191,
             personality: "Demanding, protective, dry humour", speaking: "Deep, deliberate, carries across a pool deck", genres: ["Drama", "Sports", "Thriller"],
             dna: "zmf-marcus, reading glasses on a cord", seed: 117_552, bio: "Veteran character actor; mentors every young cast he works with."),
        Spec(key: "dorian", name: "Dorian Okafor-Reyes", age: 24...32, appearance: "bright expressive eyes, wide grin", hair: "short black curls with a fade",
             eyes: "dark brown", skin: "medium-brown skin", build: "toned, agile", height: 180,
             personality: "Magnetic, mischievous, loyal", speaking: "Musical, energetic", genres: ["Action", "Comedy", "Fantasy"],
             dna: "zmf-dorian, small silver ear stud", seed: 556_013, bio: "Stunt-trained performer who loves physical comedy and big set pieces."),
        Spec(key: "ezra", name: "Ezra Thornquist", age: 28...38, appearance: "angular face, intense brooding gaze, light stubble", hair: "swept-back dark auburn hair",
             eyes: "green", skin: "pale skin", build: "tall and lean", height: 190,
             personality: "Intense, cerebral, haunted", speaking: "Soft, clipped, deliberate pauses", genres: ["Fantasy", "Thriller", "Science Fiction"],
             dna: "zmf-ezra, heterochromia-free, sharp widow's peak", seed: 903_377, bio: "Specialises in morally complicated heroes and elegant villains."),
        Spec(key: "imani", name: "Imani Solberg", age: 20...26, appearance: "confident smile, high cheekbones", hair: "long box braids often tied up",
             eyes: "dark brown", skin: "dark brown skin", build: "athletic swimmer's build", height: 175,
             personality: "Natural leader, warm, blunt", speaking: "Clear, encouraging, quick-witted", genres: ["Sports", "Drama", "Comedy"],
             dna: "zmf-imani, gold hoop earrings", seed: 241_668, bio: "Team-captain energy on and off screen; an anchor for ensemble casts."),
        Spec(key: "juniper", name: "Juniper Hale", age: 17...22, appearance: "round face, curious wide eyes, freckles", hair: "copper-red bob",
             eyes: "grey-green", skin: "fair freckled skin", build: "petite", height: 160,
             personality: "Curious, earnest, brave", speaking: "Bright, fast, expressive", genres: ["Fantasy", "Family", "Adventure"],
             dna: "zmf-juniper, chipped front tooth smile", seed: 688_120, bio: "A fearless young lead suited to coming-of-age adventures."),
        Spec(key: "selene", name: "Selene Marchetti-Vos", age: 30...40, appearance: "elegant features, composed expression", hair: "sleek black hair in a low bun",
             eyes: "amber", skin: "light olive skin", build: "slender", height: 172,
             personality: "Poised, strategic, hidden warmth", speaking: "Low, smooth, controlled", genres: ["Thriller", "Drama", "Fantasy"],
             dna: "zmf-selene, beauty mark above lip", seed: 774_509, bio: "Known for queens, spies and anyone who is always three moves ahead."),
        Spec(key: "lark", name: "Lark Benedetti", age: 22...28, appearance: "sunny open face, soft smile", hair: "long wavy honey-blonde hair",
             eyes: "blue", skin: "light skin with a summer tan", build: "athletic", height: 168,
             personality: "Optimistic, romantic, stubborn", speaking: "Warm, lilting, conversational", genres: ["Romance", "Comedy", "Musical"],
             dna: "zmf-lark, tiny star tattoo behind ear", seed: 135_846, bio: "Romantic-comedy lead with a gift for improvisation."),
        Spec(key: "noor", name: "Noor Valcourt", age: 26...34, appearance: "striking dark eyebrows, determined look", hair: "shoulder-length dark wavy hair",
             eyes: "dark brown", skin: "warm beige skin", build: "strong, lithe", height: 170,
             personality: "Resilient, sardonic, fiercely loyal", speaking: "Crisp, confident, dry delivery", genres: ["Action", "Science Fiction", "Drama"],
             dna: "zmf-noor, thin scar on chin", seed: 467_302, bio: "Action-drama specialist who performs her own fight choreography."),
    ]

    /// Idempotent: returns the demo actors keyed by `Spec.key`, creating any that are missing.
    @MainActor
    @discardableResult
    static func install(context: ModelContext) -> [String: DigitalActor] {
        let existing = (try? context.fetch(FetchDescriptor<DigitalActor>(predicate: #Predicate { $0.isDemoActor }))) ?? []
        var out: [String: DigitalActor] = [:]
        for (i, s) in specs.enumerated() {
            let code = String(format: "ZMF-A-DEMO%02d", i + 1)
            if let a = existing.first(where: { $0.actorCode == code }) { out[s.key] = a; continue }
            let a = DigitalActor(fullName: s.name, stageName: s.name, mode: .original)
            a.actorCode = code
            a.isDemoActor = true
            a.playingAgeLow = s.age.lowerBound; a.playingAgeHigh = s.age.upperBound
            a.appearance = s.appearance; a.hair = s.hair; a.eyeColor = s.eyes; a.skin = s.skin; a.build = s.build
            a.heightCm = s.height; a.personality = s.personality; a.speakingStyle = s.speaking; a.specialtyGenres = s.genres
            a.promptDNA = s.dna; a.visualSeed = s.seed
            a.biography = s.bio + " (Built-in fictional ZMF demo actor — not a real person.)"
            a.demoVoiceResource = "demo_\(s.key)"
            a.voiceMode = VoiceMode.cloned.rawValue
            let c = ConsentRecord(subjectName: s.name, grantedBy: "ZMF (fictional demo actor)", isFictional: true)
            c.actor = a
            context.insert(a)
            context.insert(c)
            out[s.key] = a
        }
        try? context.save()
        return out
    }
}
