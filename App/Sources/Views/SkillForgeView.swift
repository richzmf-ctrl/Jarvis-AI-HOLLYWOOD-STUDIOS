import SwiftUI
import JarvisCore

/// Infinity Skill Forge: library with versions, validation, approval, rollback and performance history.
/// On device the forge composes declarative workflows from signed native tools; new native code is only
/// ever a proposal that must go through the owner's Xcode build and signing.
struct SkillForgeView: View {
    @EnvironmentObject var model: AppModel
    @State private var capability = ""
    @State private var inputType = "fountainText"
    @State private var outputType = "srtText"
    @State private var report: SkillTestReport?
    @State private var draft: SkillManifest?
    @State private var message: String?
    @State private var library: [SkillManifest] = []

    var body: some View {
        List {
            Section("Forge a new skill") {
                TextField("Capability id (e.g. subtitles.fromScript)", text: $capability).textInputAutocapitalization(.never)
                HStack { TextField("Input type", text: $inputType); Image(systemName: "arrow.right"); TextField("Output type", text: $outputType) }
                    .textInputAutocapitalization(.never).font(.caption.monospaced())
                Button("Design & test") { forge() }.disabled(capability.isEmpty).jarvisButton()
                if let d = draft {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(d.skillID)@\(d.version) — \(d.status.rawValue)").font(.subheadline.bold())
                        switch d.implementation {
                        case .workflow(let wf): Text(wf.steps.map { $0.tool }.joined(separator: " → ")).font(.caption.monospaced())
                        case .sourceProposal(let src): Text("Needs new native code — compile & sign on your Mac:").font(.caption); Text(src).font(.caption2.monospaced()).lineLimit(12)
                        case .native(let t): Text("Native tool \(t)").font(.caption)
                        }
                        if let r = report {
                            ForEach(r.results, id: \.test) { t in
                                Label("\(t.test): \(t.passed ? "PASS" : "FAIL") \(String(format: "%.1f ms", t.durationMs)) \(t.detail)", systemImage: t.passed ? "checkmark.circle" : "xmark.octagon")
                                    .font(.caption).foregroundStyle(t.passed ? .green : .red)
                            }
                        }
                        if report?.passed == true && d.status == .validated { Button("Approve & activate") { approve(d) }.jarvisButton() }
                    }
                }
            }.listRowBackground(Theme.panel)
            if let message { Text(message).font(.caption).foregroundStyle(Theme.glow).listRowBackground(Theme.panel) }
            Section("Skill library (\(library.count) versions)") {
                ForEach(Dictionary(grouping: library, by: { $0.skillID }).keys.sorted(), id: \.self) { id in
                    let versions = library.filter { $0.skillID == id }
                    DisclosureGroup {
                        ForEach(versions, id: \.version) { v in
                            let perf = try? model.forge.performance(skillID: v.skillID, version: v.version)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("v\(v.version) · \(v.status.rawValue) · by \(v.createdBy)").font(.caption.bold())
                                Text("Provides: \(v.provides.joined(separator: ", "))").font(.caption2)
                                if !v.dependencies.isEmpty { Text("Depends on: \(v.dependencies.joined(separator: ", "))").font(.caption2) }
                                Text("Inputs: \(v.inputs.map { "\($0.key):\($0.value)" }.sorted().joined(separator: ", ")) → \(v.outputs.map { "\($0.key):\($0.value)" }.sorted().joined(separator: ", "))").font(.caption2.monospaced())
                                Text("Hardware: ≥\(v.hardware.minMemoryBytes >> 20) MB\(v.hardware.needsNeuralEngine ? ", Neural Engine" : "")\(v.hardware.needsCamera ? ", camera" : "") · tests: \(v.validationTests.count)").font(.caption2)
                                if let perf, perf.runs > 0 { Text("Runs \(perf.runs), success \(perf.successes), mean \(String(format: "%.1f", perf.meanMs)) ms").font(.caption2) }
                            }
                        }
                        if versions.filter({ $0.status == .active || $0.status == .superseded }).count > 1 {
                            Button("Roll back to previous version") { rollback(id) }.font(.caption)
                        }
                    } label: {
                        HStack { Text(id).font(.subheadline); Spacer(); Text(versions.last?.status.rawValue ?? "").font(.caption2).foregroundStyle(.secondary) }
                    }
                }
            }.listRowBackground(Theme.panel)
        }
        .scrollContentBackground(.hidden).background(Theme.background)
        .navigationTitle("Skill Forge")
        .onAppear(perform: reload)
    }

    private func reload() { library = (try? model.forge.library()) ?? [] }

    private func forge() {
        do {
            let p = try model.forge.propose(capability: capability, inputs: ["input": inputType], output: (name: "output", type: outputType))
            try model.forge.put(p)
            if case .sourceProposal = p.implementation {
                report = nil
                message = "No combination of installed tools produces \(outputType). A native-code proposal was saved with status requiresSignedBuild; nothing was installed."
            } else {
                report = try model.forge.test(p)
                message = report!.passed ? "Validation passed. Approve to activate." : "Validation failed; the skill was not activated."
            }
            draft = try model.forge.versions(p.skillID).first { $0.version == p.version }
        } catch { message = "\(error)" }
        reload()
    }

    private func approve(_ d: SkillManifest) {
        do { try model.forge.approve(skillID: d.skillID, version: d.version); message = "\(d.skillID)@\(d.version) is ACTIVE."; draft = try model.forge.active(d.skillID) }
        catch { message = "\(error)" }
        reload()
    }

    private func rollback(_ id: String) {
        do { let m = try model.forge.rollback(skillID: id); message = "Rolled back to \(m.skillID)@\(m.version)" } catch { message = "\(error)" }
        reload()
    }
}
