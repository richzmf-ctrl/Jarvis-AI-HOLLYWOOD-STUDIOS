import Foundation

public struct AssistantResponse: Sendable {
    public var intent: ProductionIntent
    public var message: String
    public var analysis: CapabilityAnalysis?
    public var proposals: [SkillManifest]
    public var startedJobIDs: [String]
    public var usedModel: String?      // nil = deterministic rules only
}

/// Central coordinator: request → intent → capability analysis → job / proposal / honest blocker.
public final class JarvisAssistant: @unchecked Sendable {
    public let store: ProjectStore
    public let forge: SkillForge
    public let queue: JobQueue
    public var llm: LocalLanguageModel?
    public let router = IntentRouter()

    /// Best locally executable alternative when a capability is missing.
    public static let alternatives: [String: String] = [
        "actor.render": "No on-device photoreal actor generator is installed. Alternatives: film a practical stand-in (replaced/graded in post), import pre-rendered co-star footage, or use the companion computer with a renderer you install.",
        "image.generate": "No local image-generation model is installed. Alternatives: import a photo/plate from your library or a virtual set, or use the companion computer with a local diffusion model.",
        "video.kenBurns": "Establishing shots can be made from a still plate with a slow push-in on the timeline once a plate exists.",
        "music.generate": "No local music model is bundled. Alternatives: import music you own or license, record your own, or use a companion-hosted local music model.",
        "set.plate": "Add a background plate to the virtual set (photo or video you shot of the location, or an imported environment).",
        "timeline.trailer": "Trailer assembly is not yet a registered skill; JARVIS can build a trailer plan document and you can cut it on the timeline.",
        "lipsync": "Lip synchronisation for digital actors requires a facial-animation model that is not installed.",
    ]

    public init(store: ProjectStore, forge: SkillForge, queue: JobQueue, llm: LocalLanguageModel? = nil) {
        self.store = store; self.forge = forge; self.queue = queue; self.llm = llm
    }

    public func handle(_ text: String, projectID: String?, hardware: HardwareProfile = .detectGeneric(),
                       taskAvailable: (AITask) -> Bool = { _ in true }) async throws -> AssistantResponse {
        var intent = router.route(text)
        var usedModel: String?
        if case .unknown = intent, let llm {
            intent = try await classifyWithModel(text, llm: llm)
            usedModel = llm.identifier
            if case .unknown = intent {
                // Conversational answer from the local model; no production action taken.
                let reply = try await llm.complete(system: Self.systemPrompt, prompt: text, maxTokens: 400)
                return AssistantResponse(intent: intent, message: reply, analysis: nil, proposals: [], startedJobIDs: [], usedModel: llm.identifier)
            }
        }
        if case .unknown = intent {
            return AssistantResponse(intent: intent, message: "I couldn't map that to a production task with my built-in rules, and no local language model is installed to interpret it. Try phrasing it as an action (e.g. “break down the script”, “add Oliver to scene 4”), or install a local model in Settings → Models.", analysis: nil, proposals: [], startedJobIDs: [], usedModel: nil)
        }
        if case .status = intent {
            guard let p = projectID else { return .init(intent: intent, message: "No production selected.", analysis: nil, proposals: [], startedJobIDs: [], usedModel: usedModel) }
            return .init(intent: intent, message: try ProductionDashboard.compute(store: store, queue: queue, projectID: p).summary, analysis: nil, proposals: [], startedJobIDs: [], usedModel: usedModel)
        }
        let analysis = try forge.analyse(requiredCapabilities: intent.requiredCapabilities, hardware: hardware, taskAvailable: taskAvailable)
        if !analysis.canProceed {
            var proposals: [SkillManifest] = []
            var lines = ["To do that I need: \(analysis.required.joined(separator: ", ")).",
                         "Installed: \(analysis.available.isEmpty ? "none" : analysis.available.keys.sorted().joined(separator: ", ")).",
                         "Missing: \(analysis.missing.joined(separator: ", "))."]
            for cap in analysis.missing {
                let proposal = try forge.propose(capability: cap, inputs: ["projectID": "projectID"], output: (name: "result", type: cap + ".result"))
                try forge.put(proposal)
                proposals.append(proposal)
                lines.append("• \(cap): " + (proposal.status == .requiresSignedBuild
                    ? "no composition of installed tools can produce this; I drafted a development proposal that must be compiled into a signed build before it can be tested."
                    : "drafted workflow \(proposal.skillID)@\(proposal.version); it needs testing and your approval."))
                if let alt = Self.alternatives[cap] ?? Self.alternatives.first(where: { cap.hasPrefix($0.key) })?.value { lines.append("  Alternative now: \(alt)") }
            }
            return AssistantResponse(intent: intent, message: lines.joined(separator: "\n"), analysis: analysis, proposals: proposals, startedJobIDs: [], usedModel: usedModel)
        }
        // All capabilities installed: run core-executable intents now.
        var jobs: [String] = []
        var msg = "All required capabilities are installed (\(analysis.available.values.sorted().joined(separator: ", ")))."
        if let p = projectID {
            switch intent {
            case .beginProduction:
                let out = try forge.execute(capability: "pipeline.beginProduction", inputs: ["projectID": .string(p)])
                if let id = out["jobID"]?.string { jobs.append(id); msg += " Started JARVIS — BEGIN PRODUCTION (job \(id))." }
            case .adaptSource(let mode, _):
                let out = try forge.execute(capability: "script.adaptPlan", inputs: ["projectID": .string(p), "mode": .string(mode.rawValue)])
                let acts = out["acts"]?.list ?? []
                msg += " Built a \(mode.displayName.lowercased()) plan with \(acts.count) acts (document \(out["documentID"]?.string ?? "")):"
                for act in acts { if let o = act.object { msg += "\n• \(o["act"]?.string ?? ""): \(o["minutes"]?.description ?? "") min ← \(o["chapters"]?.list?.map { $0.description }.joined(separator: ", ").nilIfEmpty ?? "new material")" } }
                msg += llm == nil ? "\nScene-by-scene drafting needs a local language model (none installed), so I stopped at the plan." : "\nReady to draft scenes with \(llm!.identifier)."
            case .assembleCut(let name, _):
                let out = try forge.execute(capability: "timeline.assemble", inputs: ["projectID": .string(p), "name": .string(name)])
                msg += " Assembled “\(name)” (timeline \(out["timelineID"]?.string ?? "?"))."
                if let missing = out["missingScenes"]?.list, !missing.isEmpty { msg += " Scenes without usable takes: \(missing.map { $0.description }.joined(separator: ", "))." }
            case .qualityControl:
                let out = try forge.execute(capability: "qc.continuity", inputs: ["projectID": .string(p)])
                msg += "\n" + (out["issues"]?.list?.map { "• " + $0.description }.joined(separator: "\n") ?? "")
            case .createDigitalActor(let name):
                let out = try forge.execute(capability: "actor.profile", inputs: ["projectID": .string(p), "name": .string(name ?? "New Actor")])
                msg += " Created digital actor \(out["actorID"]?.string ?? "")."
            default:
                msg += " Ready for the platform executor."
            }
        }
        return AssistantResponse(intent: intent, message: msg, analysis: analysis, proposals: [], startedJobIDs: jobs, usedModel: usedModel)
    }

    static let systemPrompt = """
    You are J.A.R.V.I.S., the private on-device production assistant of an independent film studio. \
    You run locally; never claim to have performed an action you did not perform. Be concise and practical.
    """

    static let intentNames = ["adapt", "breakdown", "shotlist", "schedule", "add_costar", "replace_background", "add_effect",
                              "establishing_shot", "record", "assemble_cut", "trailer", "color_grade", "mix_audio", "music", "qc",
                              "export", "begin_production", "status", "create_actor", "none"]

    func classifyWithModel(_ text: String, llm: LocalLanguageModel) async throws -> ProductionIntent {
        let prompt = """
        Classify the film-production instruction into exactly one label from this list and reply with only the label:
        \(Self.intentNames.joined(separator: ", "))
        Instruction: \(text)
        """
        let raw = try await llm.complete(system: Self.systemPrompt, prompt: prompt, maxTokens: 8)
        let label = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        switch label {
        case "adapt": return .adaptSource(mode: IntentRouter.adaptationMode(text.lowercased()), sourceHint: nil)
        case "breakdown": return .breakdownScript
        case "shotlist": return .generateShotList(scene: IntentRouter.sceneNumber(text.lowercased()))
        case "schedule": return .generateSchedule
        case "add_costar": return .addCoStar(character: "", target: .lastRecorded)
        case "replace_background": return .replaceBackground(description: text, target: .lastRecorded)
        case "add_effect": return .addEnvironmentEffect(effect: "snow", region: nil, target: .lastRecorded)
        case "establishing_shot": return .generateEstablishingShot(scene: nil)
        case "record": return .recordScene(scene: IntentRouter.sceneNumber(text.lowercased()))
        case "assemble_cut": return .assembleCut(name: "First Cut", scenes: nil)
        case "trailer": return .createTrailer(kind: "official")
        case "color_grade": return .colorGrade(look: text)
        case "mix_audio": return .mixAudio
        case "music": return .composeMusic(mood: nil)
        case "qc": return .qualityControl
        case "export": return .export(resolution: nil, codec: nil)
        case "begin_production": return .beginProduction
        case "status": return .status
        case "create_actor": return .createDigitalActor(name: nil)
        default: return .unknown(text)
        }
    }
}

extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }
