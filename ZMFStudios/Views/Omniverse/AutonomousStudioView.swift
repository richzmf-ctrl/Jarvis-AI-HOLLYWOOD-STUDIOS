import SwiftUI
import SwiftData

struct AutonomousStudioView: View {
    @Environment(\.modelContext) private var context
    @Environment(JarvisDirector.self) private var jarvis
    @Query(sort: \RenderJob.createdAt, order: .reverse) private var jobs: [RenderJob]
    @State private var studio = AutonomousStudio.shared
    @AppStorage(AutonomousStudio.virtualShotsKey) private var virtualShots = 4

    var body: some View {
        let autoJobs = jobs.filter { $0.kind == "autonomous" }
        List {
            Section {
                Toggle("Autonomous Studio Mode", isOn: Binding(get: { studio.settings.enabled }, set: { on in
                    studio.settings.enabled = on
                    if on { studio.attach(container: context.container, jarvis: jarvis); studio.start() } else { studio.stop() }
                }))
                .tint(ZMF.gold)
                if studio.settings.enabled {
                    Button(studio.settings.paused ? "Resume" : "Pause") { studio.setPaused(!studio.settings.paused) }
                        .foregroundStyle(ZMF.gold)
                }
                HStack {
                    if studio.isWorking { ProgressView().tint(ZMF.gold) }
                    Text(studio.status).font(ZMF.label(12)).foregroundStyle(.white)
                }
                Button("Run one step now") {
                    studio.attach(container: context.container, jarvis: jarvis)
                    Task { await studio.step() }
                }
                .disabled(studio.isWorking)
                Text("Runs while the app is open and, when iOS grants background processing time, in the background. Heavy work waits when the iPhone is warm. Every job is checkpointed and resumes after interruption.")
                    .font(ZMF.label(11)).foregroundStyle(ZMF.muted)
            }
            Section("Limits") {
                Stepper(String(format: "Storage limit: %.0f GB", studio.settings.maxStorageGB), value: $studio.settings.maxStorageGB, in: 1...200, step: 1)
                Stepper("Productions per phase: \(studio.settings.maxProductionsPerPhase)", value: $studio.settings.maxProductionsPerPhase, in: 1...50)
                Stepper("Storyboard frames per production: \(studio.settings.storyboardFramesPerProduction)", value: $studio.settings.storyboardFramesPerProduction, in: 0...60)
                Stepper("Virtual-production shots per production: \(virtualShots)", value: $virtualShots, in: 0...40)
                VStack(alignment: .leading) {
                    Text("Minimum measured quality: \(Int(studio.settings.minimumQuality * 100))%")
                    Slider(value: $studio.settings.minimumQuality, in: 0.3...0.9)
                }
                Toggle("Only while charging", isOn: $studio.settings.onlyWhileCharging)
                Toggle("May create new fictional actors", isOn: $studio.settings.allowNewFictionalActors)
                Toggle("May plan future phases", isOn: $studio.settings.allowPhaseGeneration)
            }
            Section("Consent restrictions (always on)") {
                Label("Only original fictional actors or actors with recorded likeness + voice consent", systemImage: "checkmark.shield.fill").foregroundStyle(ZMF.success)
                Label("Never uses third-party IP or unverified-rights source material", systemImage: "lock.fill").foregroundStyle(ZMF.success)
                Label("Never publishes or exports anything — the director decides", systemImage: "hand.raised.fill").foregroundStyle(ZMF.success)
                Label("Never rewrites canon; conflicts wait for the director", systemImage: "book.closed.fill").foregroundStyle(ZMF.success)
            }
            Section("What J.A.R.V.I.S. does on its own") {
                ForEach(AutonomousCapability.allCases) { c in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(c.rawValue). \(c.title)").font(ZMF.label(12)).foregroundStyle(.white)
                        Text(c.how).font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                    }
                }
            }
            Section("Queue") {
                if autoJobs.isEmpty { Text("Nothing queued.").foregroundStyle(ZMF.muted) }
                ForEach(autoJobs) { j in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack { Text(j.productionTitle).foregroundStyle(.white); Spacer(); StatusPill(text: j.status, color: j.jobStatus == .done ? ZMF.success : ZMF.gold) }
                        Text(AutonomousStage(rawValue: min(j.completedSteps, AutonomousStage.allCases.count - 1))?.title ?? "").font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                        XPBar(fraction: j.progress, height: 4)
                        if j.jobStatus == .paused {
                            Button("Resume after resolving conflicts") { j.status = JobStatus.queued.rawValue; j.completedSteps = AutonomousStage.continuity.rawValue }
                                .font(ZMF.label(11)).buttonStyle(.borderless).foregroundStyle(ZMF.gold)
                        }
                    }
                }
            }
            Section("Log") {
                ForEach(Array(studio.log.prefix(40).enumerated()), id: \.offset) { _, l in Text(l).font(ZMF.label(10)).foregroundStyle(ZMF.muted) }
            }
        }
        .zmfScreen()
        .navigationTitle("Autonomous Studio")
    }
}
