import SwiftUI
import SwiftData

/// Audience view hides classified/hidden canon; the director's Canon Vault shows everything.
struct OmniverseHubView: View {
    @Environment(\.modelContext) private var context
    @Query private var records: [OmniverseRecord]
    @Query(sort: \OmniPhase.number) private var phases: [OmniPhase]
    @Query(sort: \OmniUniverse.code) private var universes: [OmniUniverse]
    @Query(sort: \OmniCharacter.code) private var characters: [OmniCharacter]
    @Query private var conflicts: [CanonConflict]
    @AppStorage("zmf.omni.vault") private var vault = false

    var body: some View {
        let current = records.first?.currentPhase ?? 0
        let visibleUniverses = universes.filter { vault || $0.isVisibleToAudience(currentPhase: current) }
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(records.first?.name ?? "ZMF Cinematic Universe — The Infinite Omniverse").font(ZMF.title(20)).foregroundStyle(ZMF.ivory)
                    Text(phases.first(where: { $0.number == current })?.title ?? "Phase 0 — Origins").font(ZMF.caps(12)).tracking(1.5).foregroundStyle(ZMF.gold)
                    Text("\(visibleUniverses.count) universe node(s) · \(characters.count) characters · no predetermined final phase").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                }
                Toggle(isOn: $vault) {
                    Label(vault ? "Canon Vault (director — everything)" : "Audience view (revealed canon only)", systemImage: vault ? "lock.open.fill" : "eye")
                }
                .tint(ZMF.gold)
                DisclosureGroup("Master Canon Law") {
                    Text(records.first?.canonLaw ?? OmniverseSeeder.canonLaw).font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                }
            }
            Section("Explore") {
                NavigationLink { SlateView() } label: { Label("Production Slate & Watch Orders", systemImage: "rectangle.stack") }
                NavigationLink { OmniverseMapView() } label: { Label("Omniverse Map", systemImage: "point.3.connected.trianglepath.dotted") }
                NavigationLink { UniverseListView() } label: { Label("Universes, Realms & Timelines", systemImage: "circle.hexagongrid") }
                NavigationLink { CharacterIndexView() } label: { Label("Characters · WorldTreeDNA", systemImage: "tree") }
                NavigationLink { CanonLogView() } label: { Label("Canon Log (events & revisions)", systemImage: "book.closed") }
                NavigationLink { ConflictCenterView(productionCode: nil) } label: {
                    HStack {
                        Label("Continuity Conflicts", systemImage: "exclamationmark.triangle")
                        Spacer()
                        let open = conflicts.filter(\.isOpen).count
                        if open > 0 { StatusPill(text: "\(open) open", color: ZMF.warning) }
                    }
                }
                NavigationLink { AutonomousStudioView() } label: { Label("Autonomous Studio Mode", systemImage: "wand.and.stars") }
            }
            Section {
                Text("Every connection plan, crossover and revision is planned on this iPhone by rule-based J.A.R.V.I.S. planners. Nothing is uploaded. Planned slate entries are plans, not finished productions.")
                    .font(ZMF.label(11)).foregroundStyle(ZMF.muted)
            }
        }
        .zmfScreen()
        .navigationTitle("Infinite Omniverse")
        .onAppear { OmniverseSeeder.ensureFounded(context) }
    }
}

// MARK: - Slate

enum WatchOrder: String, CaseIterable, Identifiable { case release = "Release", chronological = "Chronological", universe = "By universe"; var id: String { rawValue } }

struct SlateView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \OmniPhase.number) private var phases: [OmniPhase]
    @Query(sort: \OmniSaga.order) private var sagas: [OmniSaga]
    @Query private var productions: [Production]
    @Query private var universes: [OmniUniverse]
    @Query private var records: [OmniverseRecord]
    @AppStorage("zmf.omni.vault") private var vault = false
    @State private var order: WatchOrder = .release
    @State private var message: String?

    var canon: [Production] { productions.filter { $0.isRegistered && $0.canon.createsCanon && (vault || !$0.rightsStatus.isRestricted) } }

    var body: some View {
        List {
            Section("Watch order") {
                Picker("Order", selection: $order) { ForEach(WatchOrder.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                ForEach(Array(watchList.enumerated()), id: \.element.uid) { i, p in
                    NavigationLink { ProductionDetailView(production: p) } label: { SlateRow(index: i + 1, production: p, universe: universes.first { $0.code == p.universeCode }) }
                }
                if watchList.isEmpty { Text("No registered productions yet.").foregroundStyle(ZMF.muted) }
            }
            ForEach(sagas) { saga in
                let ps = phases.filter { $0.sagaCode == saga.code }
                if !ps.isEmpty {
                    Section(saga.title) {
                        ForEach(ps) { ph in PhaseCard(phase: ph, productions: productions, vault: vault, message: $message) }
                    }
                }
            }
            Section {
                Button("Generate next phase") {
                    let p = PhaseGenerator.generateNext(context)
                    message = "Planned \(p.title). Activate it when Phase \(PhaseGenerator.roman(p.number - 1)) is complete."
                }
                if let message { Text(message).font(ZMF.label(11)).foregroundStyle(ZMF.muted) }
            }
        }
        .zmfScreen()
        .navigationTitle("Production Slate")
    }

    var watchList: [Production] {
        switch order {
        case .release: return canon.sorted { $0.releaseOrder < $1.releaseOrder }
        case .chronological: return canon.sorted { ($0.inUniverseYear ?? Int.max, $0.releaseOrder) < ($1.inUniverseYear ?? Int.max, $1.releaseOrder) }
        case .universe: return canon.sorted { ($0.universeCode, $0.releaseOrder) < ($1.universeCode, $1.releaseOrder) }
        }
    }
}

struct SlateRow: View {
    let index: Int
    let production: Production
    let universe: OmniUniverse?
    var body: some View {
        HStack(spacing: 10) {
            Text("\(index)").font(ZMF.title(16)).foregroundStyle(ZMF.gold).frame(width: 24)
            StoredImage(file: production.posterFile, placeholder: "film").frame(width: 40, height: 58).clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(production.title).foregroundStyle(.white)
                Text("\(production.omniCode) · \(universe?.name ?? production.universeCode)\(production.inUniverseYear.map { " · year \($0)" } ?? "")")
                    .font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                Text(progressText(production)).font(ZMF.label(10)).foregroundStyle(production.finalCutIsComplete ? ZMF.success : ZMF.warning)
            }
        }
    }
    func progressText(_ p: Production) -> String {
        if p.finalCutIsComplete { return p.finalCutReport.contains("VIRTUAL PRODUCTION") ? "Complete cut · virtual production (rendered)" : "Released · complete live-action cut" }
        let shots = p.allShots
        let live = shots.filter { s in s.takes.contains { $0.kind.isLiveAction } }.count
        let rendered = shots.filter { s in !s.takes.contains { $0.kind.isLiveAction } && s.takes.contains { $0.kind == .virtualProduction } }.count
        return "\(p.productionStatus.rawValue) · \(live)/\(shots.count) live-action" + (rendered > 0 ? " · \(rendered) virtual-production" : "")
    }
}

struct PhaseCard: View {
    @Environment(\.modelContext) private var context
    let phase: OmniPhase
    let productions: [Production]
    let vault: Bool
    @Binding var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(phase.title).font(ZMF.title(16)).foregroundStyle(.white)
                Spacer()
                StatusPill(text: phase.phaseStatus.rawValue, color: phase.phaseStatus == .active ? ZMF.success : ZMF.gold)
            }
            Text(phase.arc).font(ZMF.label(11)).foregroundStyle(ZMF.muted)
            ForEach(phase.slate, id: \.self) { entry in
                if let p = productions.first(where: { $0.omniCode == entry }) {
                    Label("\(p.title) (\(p.omniCode))", systemImage: p.finalCutIsComplete ? "checkmark.seal.fill" : "film").font(ZMF.label(12)).foregroundStyle(.white)
                } else {
                    HStack {
                        Label(entry.replacingOccurrences(of: "PLANNED: ", with: ""), systemImage: "calendar.badge.clock").font(ZMF.label(12)).foregroundStyle(ZMF.muted)
                        Spacer()
                        Button("Greenlight") {
                            if let p = PhaseGenerator.greenlight(entry, in: phase, context) { message = "Greenlit \(p.title) as \(p.omniCode) in \(p.universeCode)." }
                        }
                        .font(ZMF.label(11)).buttonStyle(.borderless).foregroundStyle(ZMF.gold)
                    }
                }
            }
            if !phase.finale.isEmpty { Text("Finale: \(phase.finale)").font(ZMF.label(11)).foregroundStyle(ZMF.ivory) }
            if vault {
                if !phase.newUniverseCodes.isEmpty { Text("Reveals: \(phase.newUniverseCodes.joined(separator: ", "))").font(ZMF.label(10)).foregroundStyle(ZMF.gold) }
                if !phase.crossoverCodes.isEmpty { Text("Crossovers: \(phase.crossoverCodes.joined(separator: ", "))").font(ZMF.label(10)).foregroundStyle(ZMF.gold) }
                ForEach(phase.postCreditScenes, id: \.self) { Text("Post-credit: \($0)").font(ZMF.label(10)).foregroundStyle(ZMF.muted) }
                ForEach(phase.seeds, id: \.self) { Text("Seed: \($0)").font(ZMF.label(10)).foregroundStyle(ZMF.muted) }
                ForEach(phase.consequences, id: \.self) { Text("Consequence: \($0)").font(ZMF.label(10)).foregroundStyle(ZMF.muted) }
                Text(phase.generatedBy).font(ZMF.label(9)).foregroundStyle(ZMF.muted)
            }
            if phase.phaseStatus == .planned {
                Button("Begin \(phase.title)") { PhaseGenerator.activate(phase, context); message = "\(phase.title) is now active." }
                    .font(ZMF.label(12)).buttonStyle(.borderless).foregroundStyle(ZMF.gold)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Map

struct OmniverseMapView: View {
    @Query(sort: \OmniUniverse.code) private var universes: [OmniUniverse]
    @Query private var crossovers: [OmniCrossover]
    @Query private var plans: [ConnectionPlan]
    @Query private var records: [OmniverseRecord]
    @AppStorage("zmf.omni.vault") private var vault = false
    @State private var selected: OmniUniverse?

    var body: some View {
        let phase = records.first?.currentPhase ?? 0
        let nodes = universes.filter { vault || $0.canonVisibility != .hidden }
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                Canvas { ctx, sz in
                    func pt(_ u: OmniUniverse) -> CGPoint { CGPoint(x: u.mapX * sz.width, y: u.mapY * sz.height) }
                    let byCode = Dictionary(nodes.map { ($0.code, $0) }, uniquingKeysWith: { a, _ in a })
                    // Parent links (timelines, realms)
                    for u in nodes { if let p = u.parentCode.flatMap({ byCode[$0] }) {
                        var path = Path(); path.move(to: pt(p)); path.addLine(to: pt(u))
                        ctx.stroke(path, with: .color(ZMF.gold.opacity(0.5)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                    } }
                    // Revealed (or vault-visible) connection plans
                    for plan in plans where (vault || plan.revealedToAudience) && plan.universeCodes.count > 1 {
                        guard let a = byCode[plan.universeCodes[0]], let b = byCode[plan.universeCodes[1]] else { continue }
                        var path = Path(); path.move(to: pt(a)); path.addLine(to: pt(b))
                        ctx.stroke(path, with: .color(.white.opacity(0.18)), lineWidth: 1)
                    }
                    // Crossovers / convergence
                    for x in crossovers where vault || x.canonVisibility == .revealed {
                        let pts = x.universeCodes.compactMap { byCode[$0] }.map(pt)
                        guard pts.count > 1 else { continue }
                        for i in 1..<pts.count {
                            var path = Path(); path.move(to: pts[0]); path.addLine(to: pts[i])
                            ctx.stroke(path, with: .color((x.isConvergence ? ZMF.gold : ZMF.success).opacity(0.35)), lineWidth: x.isConvergence ? 2 : 1.2)
                        }
                    }
                }
                ForEach(nodes) { u in
                    let audience = u.isVisibleToAudience(currentPhase: phase)
                    MapNode(universe: u, redacted: !audience && !vault, dimmed: !audience)
                        .position(x: u.mapX * size.width, y: u.mapY * size.height)
                        .onTapGesture { if audience || vault { selected = u } }
                }
            }
        }
        .padding(30)
        .background(RadialGradient(colors: [Color(red: 0.08, green: 0.07, blue: 0.12), .black], center: .center, startRadius: 10, endRadius: 500))
        .navigationTitle("Omniverse Map")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selected) { u in NavigationStack { UniverseDetailView(universe: u) } }
        .safeAreaInset(edge: .bottom) {
            Text(vault ? "Canon Vault: hidden and classified nodes shown (dashed = timelines/realms)." : "Classified nodes are undiscovered. Tap a revealed universe to explore it.")
                .font(ZMF.label(11)).foregroundStyle(ZMF.muted).padding(8)
        }
    }
}

struct MapNode: View {
    let universe: OmniUniverse
    let redacted: Bool
    let dimmed: Bool
    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().fill(redacted ? Color.gray.opacity(0.25) : (universe.universeKind == .earthPrime ? ZMF.gold : ZMF.panel))
                    .frame(width: universe.universeKind == .earthPrime ? 54 : 42, height: universe.universeKind == .earthPrime ? 54 : 42)
                    .overlay(Circle().stroke(redacted ? Color.gray : ZMF.gold, lineWidth: 1.5))
                Image(systemName: redacted ? "lock.fill" : universe.universeKind.symbol).foregroundStyle(redacted ? .gray : .white)
            }
            Text(redacted ? "CLASSIFIED" : universe.name).font(ZMF.caps(8)).foregroundStyle(redacted ? .gray : .white)
                .multilineTextAlignment(.center).frame(width: 96).lineLimit(2)
            if !redacted { Text(universe.code).font(ZMF.label(8)).foregroundStyle(ZMF.gold) }
        }
        .opacity(dimmed && !redacted ? 0.6 : 1)
    }
}

// MARK: - Universes

struct UniverseListView: View {
    @Query(sort: \OmniUniverse.code) private var universes: [OmniUniverse]
    @Query private var records: [OmniverseRecord]
    @AppStorage("zmf.omni.vault") private var vault = false
    var body: some View {
        let phase = records.first?.currentPhase ?? 0
        List {
            ForEach(UniverseKind.allCases) { kind in
                let list = universes.filter { $0.universeKind == kind && (vault || $0.isVisibleToAudience(currentPhase: phase)) }
                if !list.isEmpty {
                    Section(kind.rawValue) {
                        ForEach(list) { u in
                            NavigationLink { UniverseDetailView(universe: u) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text("\(u.code) · \(u.name)").foregroundStyle(.white)
                                        if u.rightsStatus.isRestricted { StatusPill(text: "Rights locked", color: ZMF.danger) }
                                        if u.canonVisibility != .revealed { StatusPill(text: u.canonVisibility.rawValue, color: ZMF.muted) }
                                    }
                                    Text(u.genreProfile.joined(separator: " · ")).font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                                }
                            }
                        }
                    }
                }
            }
        }
        .zmfScreen().navigationTitle("Universes")
    }
}

struct UniverseDetailView: View {
    @Bindable var universe: OmniUniverse
    @Query private var productions: [Production]
    @Query(sort: \OmniCharacter.code) private var characters: [OmniCharacter]
    @Query(sort: \OmniLore.code) private var lore: [OmniLore]
    @Query private var plans: [ConnectionPlan]
    @AppStorage("zmf.omni.vault") private var vault = false

    var body: some View {
        List {
            Section {
                Text(universe.name).font(ZMF.title(20)).foregroundStyle(ZMF.ivory)
                LabeledValue(label: "Permanent ID", value: universe.code)
                LabeledValue(label: "Type", value: universe.universeKind.rawValue)
                LabeledValue(label: "Genre identity", value: universe.genreProfile.joined(separator: ", "))
                LabeledValue(label: "Powers", value: universe.allowsPowers ? "Allowed (with established source)" : "None — grounded")
                if let parent = universe.parentCode { LabeledValue(label: "Branches from", value: parent) }
                if !universe.summary.isEmpty { Text(universe.summary).font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
            }
            Section("Universe rules") { ForEach(universe.rules, id: \.self) { Text($0).font(ZMF.label(12)).foregroundStyle(.white) } }
            Section("Rights") {
                Picker("Rights", selection: $universe.rights) { ForEach(RightsStatus.allCases) { Text($0.rawValue).tag($0.rawValue) } }
                if !universe.rightsNote.isEmpty { Text(universe.rightsNote).font(ZMF.label(11)).foregroundStyle(ZMF.warning) }
                Text("Set “Licensed” only if you hold the rights. Restricted material can be developed privately but cannot be exported, published or used autonomously.").font(ZMF.label(10)).foregroundStyle(ZMF.muted)
            }
            Section("Productions (watch order)") {
                ForEach(productions.filter { $0.universeCode == universe.code }.sorted { $0.releaseOrder < $1.releaseOrder }) { p in
                    NavigationLink { ProductionDetailView(production: p) } label: { Text("\(p.omniCode) · \(p.title)\(p.canon.createsCanon ? "" : " (\(p.canon.rawValue))")").foregroundStyle(.white) }
                }
            }
            Section("Characters") {
                ForEach(characters.filter { $0.universeCode == universe.code && (vault || $0.visibility == CanonVisibility.revealed.rawValue) }) { c in
                    NavigationLink { OmniCharacterDetailView(character: c) } label: { Text("\(c.code) · \(c.name)\(c.status == .deceased ? " †" : "")").foregroundStyle(.white) }
                }
            }
            let entries = lore.filter { $0.universeCode == universe.code }
            if !entries.isEmpty {
                Section("Locations, civilizations, artifacts, powers") {
                    ForEach(entries) { l in Label("\(l.name)", systemImage: l.loreKind.symbol).font(ZMF.label(12)).foregroundStyle(.white) }
                }
            }
            if vault {
                Section("Internal connection plans (not audience-revealed)") {
                    ForEach(plans.filter { $0.universeCode == universe.code }) { plan in ConnectionPlanView(plan: plan) }
                }
            }
        }
        .zmfScreen().navigationTitle(universe.code)
    }
}

struct ConnectionPlanView: View {
    let plan: ConnectionPlan
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(plan.productionCode).font(ZMF.caps(10)).foregroundStyle(ZMF.gold); StatusPill(text: plan.registrationClass.rawValue) }
            Text("Method: \(plan.method)").font(ZMF.label(11)).foregroundStyle(.white)
            Text("Why: \(plan.justification)").font(ZMF.label(10)).foregroundStyle(ZMF.muted)
            Text("Universes: \(plan.universeCodes.joined(separator: ", ")) · Phase \(plan.intendedPhase < 0 ? "unscheduled" : String(plan.intendedPhase))").font(ZMF.label(10)).foregroundStyle(ZMF.muted)
            if !plan.characterCodes.isEmpty { Text("Characters: \(plan.characterCodes.joined(separator: ", "))").font(ZMF.label(10)).foregroundStyle(ZMF.muted) }
            if !plan.prerequisites.isEmpty { Text("Requires: \(plan.prerequisites.joined(separator: ", "))").font(ZMF.label(10)).foregroundStyle(ZMF.muted) }
            if !plan.crossoverCandidates.isEmpty { Text("Crossover candidates: \(plan.crossoverCandidates.joined(separator: "; "))").font(ZMF.label(10)).foregroundStyle(ZMF.muted) }
            Text(plan.revealedToAudience ? "Audience-revealed" : "Internal canon only — audiences don't know yet").font(ZMF.label(10)).foregroundStyle(plan.revealedToAudience ? ZMF.success : ZMF.warning)
            Text(plan.planner).font(ZMF.label(9)).foregroundStyle(ZMF.muted)
        }
    }
}

// MARK: - Characters & WorldTreeDNA

struct CharacterIndexView: View {
    @Query(sort: \OmniCharacter.code) private var characters: [OmniCharacter]
    @AppStorage("zmf.omni.vault") private var vault = false
    @State private var search = ""
    var body: some View {
        let list = characters.filter { (vault || $0.visibility == CanonVisibility.revealed.rawValue) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
        List {
            Section { Text("Fictional characters with permanent IDs. Actors are separate: one actor playing several characters never makes them related.").font(ZMF.label(11)).foregroundStyle(ZMF.muted) }
            ForEach(list) { c in
                NavigationLink { OmniCharacterDetailView(character: c) } label: {
                    VStack(alignment: .leading) {
                        Text("\(c.name)\(c.status == .deceased ? " †" : "")").foregroundStyle(.white)
                        Text("\(c.code) · \(c.universeCode)\(c.variantOfCode.map { " · variant of \($0)" } ?? "")").font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                    }
                }
            }
        }
        .searchable(text: $search)
        .zmfScreen().navigationTitle("Characters")
    }
}

struct OmniCharacterDetailView: View {
    @Environment(\.modelContext) private var context
    @Bindable var character: OmniCharacter
    @Query(sort: \OmniCharacter.code) private var all: [OmniCharacter]
    @Query private var relationships: [OmniRelationship]
    @Query private var roles: [StoryCharacter]
    @Query private var productions: [Production]
    @State private var otherCode = ""
    @State private var kind: RelationshipKind = .friend
    @State private var newPower = ""
    @State private var reason = ""

    func name(_ code: String) -> String { all.first { $0.code == code }.map { "\($0.name) (\($0.code))" } ?? code }

    var body: some View {
        List {
            Section {
                Text(character.name).font(ZMF.title(22)).foregroundStyle(ZMF.ivory)
                LabeledValue(label: "Permanent ID", value: character.code)
                LabeledValue(label: "Universe", value: character.universeCode)
                LabeledValue(label: "Status", value: character.status.rawValue)
                if let v = character.variantOfCode { LabeledValue(label: "Variant of", value: name(v)) }
                if !character.summary.isEmpty { Text(character.summary).font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
            }
            Section("Appearances") {
                ForEach(character.appearanceCodes, id: \.self) { code in
                    Text("\(code) · \(productions.first { $0.omniCode == code }?.title ?? "")").font(ZMF.label(12)).foregroundStyle(.white)
                }
                let cast = Set(roles.filter { $0.omniCharacterCode == character.code }.compactMap { $0.actor?.displayName })
                if !cast.isEmpty { Text("Casting credit — portrayed by: \(cast.sorted().joined(separator: ", "))").font(ZMF.label(10)).foregroundStyle(ZMF.muted) }
            }
            Section("Powers") {
                if character.powers.isEmpty { Text("None established.").foregroundStyle(ZMF.muted) }
                ForEach(character.powers, id: \.self) { Text($0).foregroundStyle(.white) }
                HStack {
                    TextField("New power", text: $newPower)
                    Button("Add (documented)") {
                        Omni.revise(character.code, field: "powers", from: character.powers.joined(separator: ", "), to: (character.powers + [newPower]).joined(separator: ", "), reason: "Added by director", production: "", context)
                        character.powers.append(newPower); newPower = ""
                    }
                    .disabled(newPower.isEmpty)
                }
            }
            Section("Fictional origin") {
                TextField("Fictional genetic / mythic origin", text: $character.fictionalOrigin, axis: .vertical)
            }
            Section("WorldTreeDNA") {
                Text("Fictional cinematic relationships only — kept separate from any real-world genealogy.").font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                ForEach(WorldTree.edges(of: character.code, context)) { e in
                    Text(e.outgoing ? "\(e.kind.rawValue) \(name(e.other))" : "\(name(e.other)) — \(e.kind.rawValue.lowercased()) \(character.name)")
                        .font(ZMF.label(12)).foregroundStyle(e.kind.isFamily ? ZMF.gold : .white)
                }
                let anc = WorldTree.ancestors(of: character.code, context)
                if !anc.isEmpty { Text("Ancestry: " + anc.map { "G\($0.generation) \(name($0.code))" }.joined(separator: " · ")).font(ZMF.label(10)).foregroundStyle(ZMF.muted) }
                let desc = WorldTree.descendants(of: character.code, context)
                if !desc.isEmpty { Text("Descendants: " + desc.map { "G\($0.generation) \(name($0.code))" }.joined(separator: " · ")).font(ZMF.label(10)).foregroundStyle(ZMF.muted) }
                Picker("Relationship", selection: $kind) { ForEach(RelationshipKind.allCases) { Text($0.rawValue).tag($0) } }
                Picker("Character", selection: $otherCode) {
                    Text("Choose…").tag("")
                    ForEach(all.filter { $0.code != character.code }) { Text("\($0.name) (\($0.code))").tag($0.code) }
                }
                Button("Add to WorldTreeDNA") { WorldTree.relate(character.code, otherCode, kind, in: "", context); otherCode = "" }
                    .disabled(otherCode.isEmpty)
            }
            Section("Canon status (changes are documented revisions)") {
                TextField("Reason for change", text: $reason)
                if character.status != .deceased {
                    Button("Record death in canon", role: .destructive) { setStatus(.deceased) }.disabled(reason.isEmpty)
                } else {
                    Button("Revise: character is alive") { setStatus(.alive) }.disabled(reason.isEmpty)
                }
            }
        }
        .zmfScreen().navigationTitle(character.code)
    }

    private func setStatus(_ s: LifeStatus) {
        Omni.revise(character.code, field: "lifeStatus", from: character.lifeStatus, to: s.rawValue, reason: reason, production: character.appearanceCodes.last ?? "", context)
        character.lifeStatus = s.rawValue
        if s == .deceased { character.deathProductionCode = character.appearanceCodes.last }
        reason = ""
        try? context.save()
    }
}

// MARK: - Canon log & conflicts

struct CanonLogView: View {
    @Query(sort: \CanonicalEvent.code) private var events: [CanonicalEvent]
    @Query(sort: \CanonRevision.createdAt, order: .reverse) private var revisions: [CanonRevision]
    @Query(sort: \OmniCrossover.code) private var crossovers: [OmniCrossover]
    @AppStorage("zmf.omni.vault") private var vault = false
    var body: some View {
        List {
            Section("Canonical events") {
                if events.isEmpty { Text("Events are written when a screenplay is approved.").foregroundStyle(ZMF.muted) }
                ForEach(events.filter { vault || $0.revealed }) { e in
                    VStack(alignment: .leading) {
                        Text("\(e.code) · \(e.title)").foregroundStyle(.white)
                        Text("\(e.universeCode) · \(e.productionCode)\(e.inUniverseYear.map { " · \($0)" } ?? "")").font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                    }
                }
            }
            Section("Crossover & convergence events") {
                ForEach(crossovers.filter { vault || $0.canonVisibility == .revealed }) { x in
                    VStack(alignment: .leading) {
                        Text("\(x.code) · \(x.title)").foregroundStyle(.white)
                        Text("\(x.isConvergence ? "Convergence" : "Crossover") · \(x.universeCodes.joined(separator: ", ")) · \(x.canonVisibility.rawValue)").font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                    }
                }
            }
            Section("Revision history (append-only)") {
                if revisions.isEmpty { Text("No canon has been revised.").foregroundStyle(ZMF.muted) }
                ForEach(revisions) { r in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(r.code) · \(r.targetCode).\(r.field)").font(ZMF.label(12)).foregroundStyle(.white)
                        Text("“\(r.oldValue)” → “\(r.newValue)”").font(ZMF.label(10)).foregroundStyle(ZMF.gold)
                        Text("\(r.reason) · \(r.createdAt.formatted(date: .abbreviated, time: .shortened))").font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                    }
                }
            }
        }
        .zmfScreen().navigationTitle("Canon Log")
    }
}

struct ConflictCenterView: View {
    @Environment(\.modelContext) private var context
    let productionCode: String?
    @Query(sort: \CanonConflict.createdAt, order: .reverse) private var conflicts: [CanonConflict]
    @Query private var productions: [Production]
    @State private var note = ""

    var body: some View {
        let list = conflicts.filter { productionCode == nil || $0.productionCode == productionCode }
        List {
            Section { TextField("Explanation / reason (required to resolve)", text: $note, axis: .vertical) }
            Section("Open") {
                if !list.contains(where: \.isOpen) { Text("No open conflicts.").foregroundStyle(ZMF.muted) }
                ForEach(list.filter(\.isOpen)) { c in ConflictRow(conflict: c, production: productions.first { $0.omniCode == c.productionCode }, note: $note) }
            }
            Section("History") {
                ForEach(list.filter { !$0.isOpen }) { c in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(c.code) · \(c.category)").font(ZMF.label(11)).foregroundStyle(.white)
                        Text(c.detail).font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                        Text("\(c.conflictState.rawValue)\(c.resolutionNote.isEmpty ? "" : ": \(c.resolutionNote)")").font(ZMF.label(10)).foregroundStyle(ZMF.gold)
                    }
                }
            }
        }
        .zmfScreen().navigationTitle("Continuity Conflicts")
    }
}

struct ConflictRow: View {
    @Environment(\.modelContext) private var context
    let conflict: CanonConflict
    let production: Production?
    @Binding var note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                StatusPill(text: conflict.conflictSeverity.rawValue, color: conflict.conflictSeverity == .blocker ? ZMF.danger : ZMF.warning)
                Text(conflict.category).font(ZMF.label(11)).foregroundStyle(ZMF.gold)
                Spacer()
                Text(conflict.productionCode).font(ZMF.label(10)).foregroundStyle(ZMF.muted)
            }
            Text(conflict.detail).font(ZMF.label(12)).foregroundStyle(.white)
            HStack(spacing: 14) {
                Button("Acknowledge") { OmniContinuity.acknowledge(conflict, note: note, context) }
                if conflict.category == ConflictCategory.death.rawValue {
                    Button("Revise canon") { OmniContinuity.reviseDeath(conflict, explanation: note, context) }
                }
                if conflict.category == ConflictCategory.crossover.rawValue, let production {
                    Button("Plan crossover") { OmniContinuity.planCrossover(conflict, production: production, context) }
                }
                if let production {
                    Button("Alternate timeline") { OmniContinuity.branchAlternateTimeline(production, reason: note, context) }
                }
            }
            .font(ZMF.label(11)).buttonStyle(.borderless).foregroundStyle(ZMF.gold)
            .disabled(note.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.vertical, 4)
    }
}

/// Production hub card: registration, plan and rights.
struct OmniRegistrationSection: View {
    @Environment(\.modelContext) private var context
    @Bindable var production: Production
    @Query private var plans: [ConnectionPlan]
    @Query private var universes: [OmniUniverse]

    var body: some View {
        Section("Omniverse registration") {
            if production.isRegistered {
                LabeledValue(label: "Production ID", value: production.omniCode)
                LabeledValue(label: "Universe", value: "\(production.universeCode) · \(universes.first { $0.code == production.universeCode }?.name ?? "")")
                LabeledValue(label: "Classification", value: production.registrationClass)
                LabeledValue(label: "Phase", value: "\(production.phaseNumber) · release #\(production.releaseOrder)")
                Picker("Canon role", selection: $production.canonRole) { ForEach(CanonRole.allCases) { Text($0.rawValue).tag($0.rawValue) } }
                Stepper("In-universe year: \(production.inUniverseYear.map(String.init) ?? "unset")",
                        onIncrement: { production.inUniverseYear = (production.inUniverseYear ?? Calendar.current.component(.year, from: Date())) + 1 },
                        onDecrement: { production.inUniverseYear = (production.inUniverseYear ?? Calendar.current.component(.year, from: Date())) - 1 })
                if production.rightsStatus.isRestricted {
                    Label("Rights restricted: private development only. Export and publishing are locked.", systemImage: "lock.fill").font(ZMF.label(11)).foregroundStyle(ZMF.danger)
                }
                if let plan = plans.first(where: { $0.productionCode == production.omniCode }) {
                    DisclosureGroup("Connection plan") { ConnectionPlanView(plan: plan) }
                }
                NavigationLink { ConflictCenterView(productionCode: production.omniCode) } label: { Label("Continuity conflicts", systemImage: "exclamationmark.triangle") }
            } else {
                Button("Register in the Omniverse now") { UniverseRegistrar.register(production, context); try? context.save() }
            }
        }
    }
}

/// Shown before screenplay approval.
struct ContinuityApprovalSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let production: Production
    let report: OmniContinuityReport
    let onApprove: () -> Void

    var body: some View {
        let open = OmniContinuity.openBlockers(production, context)
        List {
            Section {
                Text(report.engine).font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                Text(open.isEmpty ? "No canon blockers. The screenplay can be approved." : "\(open.count) blocker(s) must be resolved — by documented revision, a planned crossover, an alternate timeline, or acknowledgement with a reason.")
                    .foregroundStyle(open.isEmpty ? ZMF.success : ZMF.warning)
            }
            Section("Findings") {
                ForEach(report.issues) { i in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack { StatusPill(text: i.severity.rawValue, color: i.severity == .blocker ? ZMF.danger : i.severity == .warning ? ZMF.warning : ZMF.muted); Text(i.category.rawValue).font(ZMF.label(11)).foregroundStyle(ZMF.gold) }
                        Text(i.detail).font(ZMF.label(12)).foregroundStyle(.white)
                    }
                }
                if report.issues.isEmpty { Text("Consistent with established canon.").foregroundStyle(ZMF.muted) }
            }
            Section {
                NavigationLink { ConflictCenterView(productionCode: production.omniCode) } label: { Label("Resolve conflicts", systemImage: "wrench.and.screwdriver") }
                Button("Approve screenplay & write to canon") { onApprove(); dismiss() }
                    .disabled(!open.isEmpty)
            }
        }
        .zmfScreen()
        .navigationTitle("Omniverse Continuity")
    }
}
