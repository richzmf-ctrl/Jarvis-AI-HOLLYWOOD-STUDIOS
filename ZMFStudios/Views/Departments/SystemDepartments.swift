import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct ModelManagerView: View {
    @Environment(JarvisDirector.self) private var jarvis
    @Environment(\.modelContext) private var context
    @State private var importing = false
    @State private var message: String?
    @State private var benchmarking = false

    var body: some View {
        List {
            Section {
                Text("ZMF never executes downloaded code. Models are data (Core ML weights) loaded by engines compiled into the app. No accounts, credits or cloud inference.")
                    .font(ZMF.label(12)).foregroundStyle(ZMF.muted)
            }
            Section("Built-in") {
                let llm = AppleOnDeviceEngine.availability()
                VStack(alignment: .leading, spacing: 4) {
                    HStack { Text("Apple On-Device Foundation Model").foregroundStyle(.white); Spacer(); CapabilityBadge(status: llm.available ? .available : .unavailable) }
                    Text("Language · ~3B parameters · included with iOS 26 Apple Intelligence · no download · \(llm.reason)").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack { Text("Apple Vision / Speech / NaturalLanguage").foregroundStyle(.white); Spacer(); CapabilityBadge(status: .available) }
                    Text("Faces, identity feature-prints, OCR, on-device transcription, entity extraction").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                }
            }
            Section("Installed models") {
                if jarvis.models.manifests.isEmpty {
                    Text("No models imported yet.").foregroundStyle(ZMF.muted)
                }
                ForEach(jarvis.models.manifests) { m in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Text(m.displayName).foregroundStyle(.white); Spacer(); CapabilityBadge(status: m.benchmarkSeconds != nil ? .verified : .available) }
                        Text("\(m.category.rawValue) · \(ByteCountFormatter.string(fromByteCount: m.fileSizeBytes, countStyle: .file)) · ~\(m.estimatedMemoryMB) MB").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                        Text("Ops: \(m.operations.joined(separator: ", ")) · \(m.resolutions.joined(separator: ", "))").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                        Text("License: \(m.license)").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                        if let b = m.benchmarkSeconds { Text(String(format: "Benchmark: %.1f s · %@ · %@", b, m.benchmarkNote ?? "", m.verifiedDevice ?? "")).font(ZMF.label(11)).foregroundStyle(ZMF.success) }
                    }
                    .swipeActions { Button("Delete", role: .destructive) { jarvis.models.remove(m) } }
                }
            }
            Section("Import (manual, offline)") {
                Button { importing = true } label: { Label("Import Core ML Stable Diffusion folder", systemImage: "folder.badge.plus") }
                Text("Download a compiled Core ML Stable Diffusion model on any device (e.g. Apple's 'coreml-stable-diffusion-2-1-base-palettized' split-einsum build from Hugging Face), unzip it into Files, then pick the folder containing TextEncoder.mlmodelc, Unet.mlmodelc, VAEDecoder.mlmodelc, vocab.json and merges.txt.")
                    .font(ZMF.label(11)).foregroundStyle(ZMF.muted)
            }
            Section("Benchmarks (on this iPhone)") {
                Button { bench { await jarvis.benchmarkLanguage() } } label: { Label("Benchmark language model", systemImage: "speedometer") }
                Button { bench { await jarvis.benchmarkDiffusion(context: context) } } label: { Label("Benchmark image model", systemImage: "speedometer") }
                    .disabled(jarvis.models.diffusionModel == nil)
                if benchmarking { ProgressView() }
                if let message { Text(message).font(ZMF.label(12)).foregroundStyle(.white) }
                LabeledValue(label: "Device", value: jarvis.device.deviceModel)
                LabeledValue(label: "Physical memory", value: String(format: "%.1f GB", jarvis.device.totalMemoryGB))
                LabeledValue(label: "Memory available to app", value: String(format: "%.0f MB", jarvis.device.availableMemoryMB))
                LabeledValue(label: "Thermal", value: jarvis.device.thermalLabel)
            }
        }
        .zmfScreen()
        .navigationTitle("Model Manager")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                do { let m = try jarvis.models.importDiffusionFolder(url); message = "Imported \(m.displayName). Run the benchmark to verify it on this device." }
                catch { message = error.localizedDescription }
            case .failure(let e): message = e.localizedDescription
            }
        }
    }

    private func bench(_ op: @escaping () async -> String) {
        benchmarking = true
        Task { message = await op(); benchmarking = false; jarvis.device.refresh() }
    }
}

struct CapabilityReportView: View {
    @Environment(JarvisDirector.self) private var jarvis
    var body: some View {
        List {
            Section {
                Text("Truthful status of every engine. Features marked unavailable are never simulated as finished work.").font(ZMF.label(12)).foregroundStyle(ZMF.muted)
            }
            ForEach(jarvis.models.capabilityReport()) { c in
                VStack(alignment: .leading, spacing: 6) {
                    HStack { Text(c.category.rawValue).font(ZMF.label(14)).foregroundStyle(.white); Spacer(); CapabilityBadge(status: c.status) }
                    Text("Engine: \(c.engine)").font(ZMF.label(11)).foregroundStyle(ZMF.gold)
                    Text(c.explanation).font(ZMF.label(12)).foregroundStyle(ZMF.muted)
                    if c.alternative != "—" { Text("Alternative: \(c.alternative)").font(ZMF.label(12)).foregroundStyle(.white.opacity(0.8)) }
                }
                .padding(.vertical, 4)
            }
            Section("Model evolution (how capabilities are added)") {
                Text("1 Identify missing capability · 2 Explain the limit · 3 Check installed models · 4 Offer a local alternative · 5 Find a compatible package · 6 Ask before importing · 7 Benchmark · 8 Enable only after verification. J.A.R.V.I.S. cannot invent neural networks or exceed hardware limits by rewriting its own instructions.")
                    .font(ZMF.label(12)).foregroundStyle(ZMF.muted)
            }
        }
        .zmfScreen()
        .navigationTitle("Capability Report")
    }
}

struct JobQueueView: View {
    @Environment(\.modelContext) private var context
    @Environment(JarvisDirector.self) private var jarvis
    @Query(sort: \RenderJob.updatedAt, order: .reverse) private var jobs: [RenderJob]
    @Query private var productions: [Production]
    var body: some View {
        List {
            JobBanner().listRowBackground(Color.clear)
            if jobs.isEmpty { Text("No jobs yet.").foregroundStyle(ZMF.muted) }
            ForEach(jobs) { j in
                VStack(alignment: .leading, spacing: 6) {
                    HStack { Text(j.title).foregroundStyle(.white); Spacer(); StatusPill(text: j.status, color: j.jobStatus == .done ? ZMF.success : (j.jobStatus == .failed ? ZMF.danger : ZMF.gold)) }
                    XPBar(fraction: j.progress, height: 4)
                    Text("Step \(j.completedSteps)/\(j.totalSteps) · \(j.updatedAt.formatted(date: .abbreviated, time: .shortened))").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                    if [.interrupted, .paused, .failed].contains(j.jobStatus), j.kind == "screenplay", let p = productions.first(where: { $0.title == j.productionTitle }) {
                        Button("Resume from checkpoint") { jarvis.runScreenplay(for: p, context: context, resume: j) }.font(ZMF.label(12)).foregroundStyle(ZMF.gold)
                    }
                    if !j.log.isEmpty { DisclosureGroup("Log") { Text(j.log).font(.system(size: 11, design: .monospaced)).foregroundStyle(ZMF.muted) } }
                }
                .swipeActions { Button("Delete", role: .destructive) { context.delete(j) } }
            }
        }
        .zmfScreen()
        .navigationTitle("Production Queue")
    }
}

struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(JarvisDirector.self) private var jarvis
    @Query private var studios: [Studio]
    @State private var backupURL: URL?
    @State private var restoring = false
    @State private var message: String?

    var body: some View {
        List {
            if let s = studios.first {
                Section("Device performance profile") {
                    Picker("Profile", selection: Binding(get: { PerformanceProfile(rawValue: s.performanceProfile) ?? .balanced }, set: { s.performanceProfile = $0.rawValue })) {
                        ForEach(PerformanceProfile.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Text((PerformanceProfile(rawValue: s.performanceProfile) ?? .balanced).summary).font(ZMF.label(12)).foregroundStyle(ZMF.muted)
                    Text("iOS limits background execution. Long jobs pause when the app leaves the foreground and resume from their last checkpoint.").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                }
                Section("Studio") {
                    TextField("Studio name", text: Binding(get: { s.name }, set: { s.name = $0 }))
                    TextField("Motto", text: Binding(get: { s.logoMotto }, set: { s.logoMotto = $0 }))
                }
            }
            Section("Privacy") {
                Label("All inference runs on this iPhone", systemImage: "iphone")
                Label("No analytics, ads or accounts", systemImage: "hand.raised")
                Label("iCloud sync: OFF (data stays local)", systemImage: "icloud.slash")
                Label("Files protected with iOS Data Protection", systemImage: "lock.shield")
                Text("ZMF makes no network requests. Models are imported manually from Files. Photos, voices, books and footage never leave the device unless you export them yourself.").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
            }
            Section("Backup & restore") {
                Button("Create local backup") {
                    do { backupURL = try BackupService.makeBackup(context: context); message = "Backup saved to Files › On My iPhone › ZMF Studios › ZMF › Backups." }
                    catch { message = error.localizedDescription }
                }
                if let backupURL { ShareLink(item: backupURL) { Label("Share backup", systemImage: "square.and.arrow.up") } }
                Button("Restore from backup…") { restoring = true }
                if let message { Text(message).font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
            }
            Section("About") {
                LabeledValue(label: "Version", value: "0.1.0 — The Rise of Hollywood")
                LabeledValue(label: "Developer", value: "ZMF Hollywood Studios")
                LabeledValue(label: "Language engine", value: jarvis.languageEngine.name)
            }
        }
        .zmfScreen()
        .navigationTitle("Settings & Privacy")
        .fileImporter(isPresented: $restoring, allowedContentTypes: [.zip]) { r in
            if case .success(let url) = r {
                do { try BackupService.stageRestore(from: url); message = "Restore staged. Quit and reopen ZMF Studios to apply it." }
                catch { message = error.localizedDescription }
            }
        }
    }
}
