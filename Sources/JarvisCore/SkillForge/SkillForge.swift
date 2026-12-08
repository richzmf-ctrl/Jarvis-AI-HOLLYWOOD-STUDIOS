import Foundation

/// A registered native (compiled, signed) tool. New native tools require a signed app build.
public struct NativeTool: Sendable {
    public let id: String
    public let summary: String
    public let inputs: [String: DataType]      // parameter -> type
    public let outputs: [String: DataType]
    public let requiredTasks: [AITask]
    public let run: @Sendable ([String: SkillValue]) throws -> [String: SkillValue]
    public init(id: String, summary: String, inputs: [String: DataType], outputs: [String: DataType],
                requiredTasks: [AITask] = [], run: @escaping @Sendable ([String: SkillValue]) throws -> [String: SkillValue]) {
        self.id = id; self.summary = summary; self.inputs = inputs; self.outputs = outputs; self.requiredTasks = requiredTasks; self.run = run
    }
}

/// Declarative workflow: permitted on-device under iOS code-signing rules because it is data, not code.
public struct WorkflowDefinition: Codable, Equatable, Sendable {
    public struct Step: Codable, Equatable, Sendable {
        public var id: String
        public var tool: String
        /// parameter -> reference: "$input.<name>", "$<stepID>.<output>", or a literal prefixed with "=".
        public var bindings: [String: String]
        public init(id: String, tool: String, bindings: [String: String]) { self.id = id; self.tool = tool; self.bindings = bindings }
    }
    public var inputs: [String: DataType]
    public var steps: [Step]
    public var outputs: [String: String]        // output name -> reference
    public init(inputs: [String: DataType], steps: [Step], outputs: [String: String]) {
        self.inputs = inputs; self.steps = steps; self.outputs = outputs
    }
}

public struct ValidationTest: Codable, Equatable, Sendable {
    public enum Assertion: Codable, Equatable, Sendable {
        case exists(String)
        case equals(String, SkillValue)
        case contains(String, String)
        case minCount(String, Int)
        case numberInRange(String, Double, Double)
    }
    public var name: String
    public var inputs: [String: SkillValue]
    public var assertions: [Assertion]
    public init(name: String, inputs: [String: SkillValue], assertions: [Assertion]) {
        self.name = name; self.inputs = inputs; self.assertions = assertions
    }
}

public struct HardwareRequirements: Codable, Equatable, Sendable {
    public var minMemoryBytes: UInt64
    public var needsNeuralEngine: Bool
    public var needsCamera: Bool
    public var companionAllowed: Bool
    public init(minMemoryBytes: UInt64 = 0, needsNeuralEngine: Bool = false, needsCamera: Bool = false, companionAllowed: Bool = true) {
        self.minMemoryBytes = minMemoryBytes; self.needsNeuralEngine = needsNeuralEngine
        self.needsCamera = needsCamera; self.companionAllowed = companionAllowed
    }
}

public enum SkillStatus: String, Codable, Sendable {
    case draft, failedValidation, validated, active, superseded, rolledBack, disabled
    case requiresSignedBuild   // a native code proposal: must be compiled & signed by the owner's build process
}

public struct SkillManifest: Codable, Equatable, Sendable {
    public enum Implementation: Codable, Equatable, Sendable {
        case native(toolID: String)
        case workflow(WorkflowDefinition)
        case sourceProposal(swiftSource: String)   // never executed on device
    }
    public var skillID: String
    public var version: String
    public var title: String
    public var provides: [String]                // capability identifiers
    public var dependencies: [String]            // tool or skill ids
    public var requiredTasks: [AITask]
    public var hardware: HardwareRequirements
    public var inputs: [String: DataType]
    public var outputs: [String: DataType]
    public var implementation: Implementation
    public var validationTests: [ValidationTest]
    public var status: SkillStatus
    public var createdBy: String                 // "builtin", "skill-forge", "owner"
    public init(skillID: String, version: String, title: String, provides: [String], dependencies: [String] = [],
                requiredTasks: [AITask] = [], hardware: HardwareRequirements = .init(), inputs: [String: DataType],
                outputs: [String: DataType], implementation: Implementation, validationTests: [ValidationTest] = [],
                status: SkillStatus = .draft, createdBy: String = "builtin") {
        self.skillID = skillID; self.version = version; self.title = title; self.provides = provides
        self.dependencies = dependencies; self.requiredTasks = requiredTasks; self.hardware = hardware; self.inputs = inputs
        self.outputs = outputs; self.implementation = implementation; self.validationTests = validationTests
        self.status = status; self.createdBy = createdBy
    }
}

public struct SkillTestReport: Equatable, Sendable {
    public struct Result: Equatable, Sendable { public let test: String; public let passed: Bool; public let detail: String; public let durationMs: Double }
    public let skillID: String
    public let version: String
    public let results: [Result]
    public var passed: Bool { !results.isEmpty && results.allSatisfy { $0.passed } }
}

public struct CapabilityAnalysis: Equatable, Sendable {
    public var required: [String]
    public var available: [String: String]       // capability -> "skillID@version"
    public var missing: [String]
    public var canProceed: Bool { missing.isEmpty }
}

public enum SkillForgeError: Error, Equatable, CustomStringConvertible {
    case unknownTool(String), unknownSkill(String), missingInput(String), badReference(String),
         notValidated(String), nothingToRollBack(String), notExecutable(String), cycle
    public var description: String {
        switch self {
        case .unknownTool(let t): return "Unknown tool \(t)"
        case .unknownSkill(let s): return "Unknown skill \(s)"
        case .missingInput(let i): return "Missing input \(i)"
        case .badReference(let r): return "Unresolvable reference \(r)"
        case .notValidated(let s): return "\(s) has not passed validation; it cannot be activated"
        case .nothingToRollBack(let s): return "No earlier version of \(s) to roll back to"
        case .notExecutable(let s): return "\(s) is a source-code proposal; it must be compiled into a signed build first"
        case .cycle: return "Workflow search exceeded limits"
        }
    }
}

/// J.A.R.V.I.S. INFINITY SKILL FORGE.
public final class SkillForge: @unchecked Sendable {
    private let store: ProjectStore
    private var db: Database { store.db }
    public private(set) var tools: [String: NativeTool] = [:]
    /// Sample inputs per data type, used to auto-generate validation tests for synthesised workflows.
    public var fixtures: [DataType: SkillValue] = [:]
    private let encoder: JSONEncoder = { let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]; return e }()

    public init(store: ProjectStore) { self.store = store }

    // MARK: Registration

    /// Registers a compiled tool and a matching built-in skill (active, version 1.0.0) if not present.
    public func registerNative(_ tool: NativeTool, provides: [String], tests: [ValidationTest] = []) throws {
        tools[tool.id] = tool
        if try versions(tool.id).isEmpty {
            let m = SkillManifest(skillID: tool.id, version: "1.0.0", title: tool.summary, provides: provides,
                                  requiredTasks: tool.requiredTasks, inputs: tool.inputs, outputs: tool.outputs,
                                  implementation: .native(toolID: tool.id), validationTests: tests, status: .active)
            try put(m)
        }
    }

    public func put(_ m: SkillManifest) throws {
        let json = String(decoding: try encoder.encode(m), as: UTF8.self)
        try db.run("INSERT OR REPLACE INTO skills(skill_id,version,manifest,status,created_at) VALUES(?,?,?,?,COALESCE((SELECT created_at FROM skills WHERE skill_id=? AND version=?),?))",
                   [.text(m.skillID), .text(m.version), .text(json), .text(m.status.rawValue), .text(m.skillID), .text(m.version),
                    .real(Date().timeIntervalSince1970)])
    }

    public func versions(_ skillID: String) throws -> [SkillManifest] {
        try db.query("SELECT manifest FROM skills WHERE skill_id=? ORDER BY created_at, version", [.text(skillID)])
            .compactMap { $0["manifest"]?.stringValue }.map { try JSONDecoder().decode(SkillManifest.self, from: Data($0.utf8)) }
            .sorted { Self.semverLess($0.version, $1.version) }
    }

    public func library() throws -> [SkillManifest] {
        try db.query("SELECT manifest FROM skills ORDER BY skill_id, created_at").compactMap { $0["manifest"]?.stringValue }
            .map { try JSONDecoder().decode(SkillManifest.self, from: Data($0.utf8)) }
    }

    public func active(_ skillID: String) throws -> SkillManifest? { try versions(skillID).last { $0.status == .active } }

    public func activeSkills() throws -> [SkillManifest] { try library().filter { $0.status == .active } }

    // MARK: 1–5 Understand, identify, search, determine, identify missing

    public func analyse(requiredCapabilities: [String], hardware: HardwareProfile? = nil,
                        taskAvailable: (AITask) -> Bool = { _ in true }) throws -> CapabilityAnalysis {
        let actives = try activeSkills()
        var available: [String: String] = [:]
        var missing: [String] = []
        for cap in requiredCapabilities {
            let match = actives.first { s in
                s.provides.contains(cap) && s.requiredTasks.allSatisfy(taskAvailable) &&
                (hardware.map { s.hardware.minMemoryBytes <= $0.physicalMemoryBytes && (!s.hardware.needsNeuralEngine || $0.hasNeuralEngine) } ?? true)
            }
            if let m = match { available[cap] = "\(m.skillID)@\(m.version)" } else { missing.append(cap) }
        }
        return CapabilityAnalysis(required: requiredCapabilities, available: available, missing: missing)
    }

    // MARK: 6–7 Design a proposal

    /// Searches for a chain of registered tools turning `from` input types into the `to` type.
    /// Returns a declarative workflow skill in `draft` status, or a native source-code proposal when no
    /// chain exists (which must go through the signed build process — never executed on device).
    public func propose(capability: String, inputs: [String: DataType], output: (name: String, type: DataType),
                        maxDepth: Int = 5) throws -> SkillManifest {
        // Breadth-first search over "available types" states.
        struct Node { var types: [DataType: String]; var steps: [WorkflowDefinition.Step] }
        var start: [DataType: String] = [:]
        for (name, type) in inputs { start[type] = "$input.\(name)" }
        var frontier = [Node(types: start, steps: [])]
        var seen: Set<String> = [Set(start.keys).sorted().joined(separator: "|")]
        let toolList = tools.values.sorted { $0.id < $1.id }
        var depth = 0
        while !frontier.isEmpty && depth < maxDepth {
            var next: [Node] = []
            for node in frontier {
                if let ref = node.types[output.type] {
                    return draft(capability, inputs, output, node.steps, ref)
                }
                for tool in toolList {
                    // Tool applicable if every input type is available.
                    var bindings: [String: String] = [:]
                    var ok = true
                    for (param, type) in tool.inputs { if let r = node.types[type] { bindings[param] = r } else { ok = false; break } }
                    guard ok else { continue }
                    let newTypes = Set(tool.outputs.values).subtracting(node.types.keys)
                    guard !newTypes.isEmpty else { continue }
                    let stepID = "s\(node.steps.count + 1)"
                    var types = node.types
                    for (oname, otype) in tool.outputs where types[otype] == nil { types[otype] = "$\(stepID).\(oname)" }
                    let key = Set(types.keys).sorted().joined(separator: "|")
                    if seen.contains(key) { continue }
                    seen.insert(key)
                    next.append(Node(types: types, steps: node.steps + [.init(id: stepID, tool: tool.id, bindings: bindings)]))
                }
            }
            for node in next where node.types[output.type] != nil {
                return draft(capability, inputs, output, node.steps, node.types[output.type]!)
            }
            frontier = next
            depth += 1
        }
        // No composition possible: produce a development proposal (source scaffold) for the signed build.
        let src = Self.nativeToolScaffold(capability: capability, inputs: inputs, output: output)
        return SkillManifest(skillID: "forge.\(capability)", version: "0.1.0", title: "Proposed native tool for \(capability)",
                             provides: [capability], inputs: inputs, outputs: [output.name: output.type],
                             implementation: .sourceProposal(swiftSource: src), status: .requiresSignedBuild, createdBy: "skill-forge")
    }

    private func draft(_ capability: String, _ inputs: [String: DataType], _ output: (name: String, type: DataType),
                       _ steps: [WorkflowDefinition.Step], _ ref: String) -> SkillManifest {
        let wf = WorkflowDefinition(inputs: inputs, steps: steps, outputs: [output.name: ref])
        var tests: [ValidationTest] = []
        let fixtureInputs = inputs.reduce(into: [String: SkillValue]()) { acc, kv in if let f = fixtures[kv.value] { acc[kv.key] = f } }
        if fixtureInputs.count == inputs.count {
            tests.append(ValidationTest(name: "auto: produces \(output.name) from fixtures", inputs: fixtureInputs, assertions: [.exists(output.name)]))
        }
        let deps = Array(Set(steps.map { $0.tool })).sorted()
        let tasks = Array(Set(deps.flatMap { tools[$0]?.requiredTasks ?? [] })).sorted { $0.rawValue < $1.rawValue }
        let existing = (try? versions("forge.\(capability)")) ?? []
        let version = existing.last.map { Self.bumpMinor($0.version) } ?? "1.0.0"
        return SkillManifest(skillID: "forge.\(capability)", version: version, title: "Workflow for \(capability)",
                             provides: [capability], dependencies: deps, requiredTasks: tasks, inputs: inputs,
                             outputs: [output.name: output.type], implementation: .workflow(wf), validationTests: tests,
                             status: .draft, createdBy: "skill-forge")
    }

    // MARK: 8 Test

    public func test(_ manifest: SkillManifest) throws -> SkillTestReport {
        var m = manifest
        var results: [SkillTestReport.Result] = []
        if case .sourceProposal = m.implementation {
            return SkillTestReport(skillID: m.skillID, version: m.version,
                                   results: [.init(test: "executable", passed: false, detail: "source proposals require a signed build", durationMs: 0)])
        }
        if m.validationTests.isEmpty {
            results.append(.init(test: "has validation tests", passed: false, detail: "no validation tests defined; refusing to validate", durationMs: 0))
        }
        for t in m.validationTests {
            let start = Date()
            do {
                let out = try execute(manifest: m, inputs: t.inputs)
                let failures = t.assertions.compactMap { Self.check($0, out) }
                let ms = Date().timeIntervalSince(start) * 1000
                results.append(.init(test: t.name, passed: failures.isEmpty, detail: failures.isEmpty ? "ok" : failures.joined(separator: "; "), durationMs: ms))
            } catch {
                results.append(.init(test: t.name, passed: false, detail: "threw: \(error)", durationMs: Date().timeIntervalSince(start) * 1000))
            }
        }
        let report = SkillTestReport(skillID: m.skillID, version: m.version, results: results)
        for r in results { try recordRun(m, success: r.passed, ms: r.durationMs, note: "validation: \(r.test) — \(r.detail)") }
        if m.status != .active {
            m.status = report.passed ? .validated : .failedValidation
            try put(m)
        }
        return report
    }

    // MARK: 9–10 Approval and registration

    /// Owner approval: only a validated version can be activated. The previously active version is kept for rollback.
    public func approve(skillID: String, version: String) throws {
        guard var m = try versions(skillID).first(where: { $0.version == version }) else { throw SkillForgeError.unknownSkill(skillID) }
        guard m.status == .validated else { throw SkillForgeError.notValidated("\(skillID)@\(version)") }
        try db.transaction {
            for var old in try versions(skillID) where old.status == .active { old.status = .superseded; try put(old) }
            m.status = .active
            try put(m)
        }
    }

    public func rollback(skillID: String) throws -> SkillManifest {
        let all = try versions(skillID)
        guard let current = all.last(where: { $0.status == .active }),
              var previous = all.last(where: { $0.status == .superseded && Self.semverLess($0.version, current.version) })
        else { throw SkillForgeError.nothingToRollBack(skillID) }
        try db.transaction {
            var c = current; c.status = .rolledBack; try put(c)
            previous.status = .active; try put(previous)
        }
        return previous
    }

    // MARK: Execution

    public func execute(skillID: String, inputs: [String: SkillValue]) throws -> [String: SkillValue] {
        guard let m = try active(skillID) else { throw SkillForgeError.unknownSkill(skillID) }
        let start = Date()
        do {
            let out = try execute(manifest: m, inputs: inputs)
            try recordRun(m, success: true, ms: Date().timeIntervalSince(start) * 1000, note: nil)
            return out
        } catch {
            try recordRun(m, success: false, ms: Date().timeIntervalSince(start) * 1000, note: "\(error)")
            throw error
        }
    }

    /// Runs the active skill providing a capability.
    public func execute(capability: String, inputs: [String: SkillValue]) throws -> [String: SkillValue] {
        guard let m = try activeSkills().first(where: { $0.provides.contains(capability) }) else { throw SkillForgeError.unknownSkill(capability) }
        return try execute(skillID: m.skillID, inputs: inputs)
    }

    func execute(manifest m: SkillManifest, inputs: [String: SkillValue]) throws -> [String: SkillValue] {
        switch m.implementation {
        case .native(let toolID):
            guard let t = tools[toolID] else { throw SkillForgeError.unknownTool(toolID) }
            for k in t.inputs.keys where inputs[k] == nil { throw SkillForgeError.missingInput(k) }
            return try t.run(inputs)
        case .sourceProposal:
            throw SkillForgeError.notExecutable(m.skillID)
        case .workflow(let wf):
            var stepOutputs: [String: [String: SkillValue]] = [:]
            func resolve(_ ref: String) throws -> SkillValue {
                if ref.hasPrefix("=") { return .string(String(ref.dropFirst())) }
                guard ref.hasPrefix("$") else { throw SkillForgeError.badReference(ref) }
                let parts = ref.dropFirst().split(separator: ".", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { throw SkillForgeError.badReference(ref) }
                if parts[0] == "input" { guard let v = inputs[parts[1]] else { throw SkillForgeError.missingInput(parts[1]) }; return v }
                guard let v = stepOutputs[parts[0]]?[parts[1]] else { throw SkillForgeError.badReference(ref) }
                return v
            }
            for step in wf.steps {
                guard let tool = tools[step.tool] else { throw SkillForgeError.unknownTool(step.tool) }
                var args: [String: SkillValue] = [:]
                for (param, ref) in step.bindings { args[param] = try resolve(ref) }
                stepOutputs[step.id] = try tool.run(args)
            }
            var out: [String: SkillValue] = [:]
            for (name, ref) in wf.outputs { out[name] = try resolve(ref) }
            return out
        }
    }

    public struct Performance: Equatable, Sendable { public let runs: Int; public let successes: Int; public let meanMs: Double }

    public func performance(skillID: String, version: String) throws -> Performance {
        let r = try db.query("SELECT COUNT(*) AS n, SUM(success) AS ok, AVG(duration_ms) AS ms FROM skill_runs WHERE skill_id=? AND version=?",
                             [.text(skillID), .text(version)]).first ?? [:]
        return Performance(runs: Int(r["n"]?.intValue ?? 0), successes: Int(r["ok"]?.intValue ?? 0), meanMs: r["ms"]?.doubleValue ?? 0)
    }

    private func recordRun(_ m: SkillManifest, success: Bool, ms: Double, note: String?) throws {
        try db.run("INSERT INTO skill_runs(skill_id,version,at,success,duration_ms,note) VALUES(?,?,?,?,?,?)",
                   [.text(m.skillID), .text(m.version), .real(Date().timeIntervalSince1970), .integer(success ? 1 : 0), .real(ms),
                    note.map { .text($0) } ?? .null])
    }

    // MARK: Helpers

    static func check(_ a: ValidationTest.Assertion, _ out: [String: SkillValue]) -> String? {
        switch a {
        case .exists(let k): return out[k] == nil || out[k] == .null ? "\(k) missing" : nil
        case .equals(let k, let v): return out[k] == v ? nil : "\(k) = \(out[k]?.description ?? "nil"), expected \(v)"
        case .contains(let k, let sub): return (out[k]?.description.contains(sub) ?? false) ? nil : "\(k) does not contain '\(sub)'"
        case .minCount(let k, let n):
            let c = out[k]?.list?.count ?? out[k]?.object?.count ?? 0
            return c >= n ? nil : "\(k) has \(c) items, expected ≥ \(n)"
        case .numberInRange(let k, let lo, let hi):
            guard let v = out[k]?.number else { return "\(k) is not a number" }
            return (lo...hi).contains(v) ? nil : "\(k) = \(v) outside \(lo)…\(hi)"
        }
    }

    public static func semverLess(_ a: String, _ b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }, pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x < y }
        }
        return false
    }

    static func bumpMinor(_ v: String) -> String {
        var p = v.split(separator: ".").map { Int($0) ?? 0 }
        while p.count < 3 { p.append(0) }
        return "\(p[0]).\(p[1] + 1).0"
    }

    static func nativeToolScaffold(capability: String, inputs: [String: DataType], output: (name: String, type: DataType)) -> String {
        let ident = capability.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
        let ins = inputs.keys.sorted().map { "\"\($0)\": \"\(inputs[$0]!)\"" }.joined(separator: ", ")
        return """
        // Skill Forge development proposal — generated, NOT compiled, NOT active.
        // Capability: \(capability)
        // Compile this into the app through the signed Xcode build, add real validation fixtures,
        // then register it with SkillForge.registerNative(_:provides:tests:).
        import JarvisCore

        public let \(ident.prefix(1).lowercased() + ident.dropFirst())Tool = NativeTool(
            id: "forge.\(capability)",
            summary: "TODO: describe \(capability)",
            inputs: [\(ins.isEmpty ? ":" : ins)],
            outputs: ["\(output.name)": "\(output.type)"],
            requiredTasks: [],
            run: { args in
                // TODO: implement with an on-device framework (Vision, Core ML, AVFoundation, Metal).
                throw SkillForgeError.notExecutable("forge.\(capability)")
            }
        )
        """
    }
}
