import SwiftUI
import SwiftData

struct StudioHomeView: View {
    @Environment(JarvisDirector.self) private var jarvis
    @Query private var studios: [Studio]
    @Query(sort: \Production.createdAt, order: .reverse) private var productions: [Production]
    @Query private var actors: [DigitalActor]
    @Query private var awards: [Award]

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let s = studios.first { header(s) }
                JobBanner()
                jarvisPanel
                statsRow
                departments
                if let p = productions.first {
                    NavigationLink { ProductionDetailView(production: p) } label: {
                        GlassCard {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    SectionHeader(title: "Continue production")
                                    Text(p.title).font(ZMF.title(20)).foregroundStyle(.white)
                                    Text(p.productionStatus.rawValue).font(ZMF.label(12)).foregroundStyle(ZMF.muted)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(ZMF.gold)
                            }
                        }
                    }
                }
            }
            .padding()
        }
        .zmfScreen()
        .navigationTitle("Studio")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func header(_ s: Studio) -> some View {
        VStack(spacing: 10) {
            Image(systemName: s.logoSymbol).font(.system(size: 40)).foregroundStyle(ZMF.goldGradient)
            Text(s.name).font(ZMF.title(28)).foregroundStyle(ZMF.ivory).multilineTextAlignment(.center)
            Text(s.rank.rawValue.uppercased()).font(ZMF.caps(11)).tracking(2.5).foregroundStyle(ZMF.gold)
            HStack {
                Text("Studio Lv \(s.level)").font(ZMF.label(12)).foregroundStyle(.white)
                XPBar(fraction: CareerMath.progressToNext(xp: s.xp))
                Text("\(s.xp) XP").font(ZMF.label(12)).foregroundStyle(ZMF.muted)
            }
            .padding(.horizontal, 30)
        }
        .padding(.vertical, 10)
    }

    private var jarvisPanel: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Circle().fill(ZMF.success).frame(width: 8, height: 8)
                    Text("J.A.R.V.I.S.").font(ZMF.caps(13)).tracking(2).foregroundStyle(ZMF.gold)
                    Spacer()
                    Text(jarvis.languageEngine.isGenerative ? "Local LLM ready" : "Rule-based mode").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                }
                ForEach(Array(jarvis.messages.suffix(3).enumerated()), id: \.offset) { _, m in
                    Text(m).font(ZMF.label(12)).foregroundStyle(.white.opacity(0.85))
                }
                HStack {
                    Label(jarvis.device.thermalLabel, systemImage: "thermometer.medium")
                    Spacer()
                    Label(String(format: "%.0f GB free", jarvis.device.freeStorageGB), systemImage: "internaldrive")
                }
                .font(ZMF.label(11)).foregroundStyle(ZMF.muted)
            }
        }
        .onAppear { jarvis.device.refresh() }
    }

    private var statsRow: some View {
        HStack(spacing: 10) {
            stat("\(actors.count)", "Actors")
            stat("\(productions.count)", "Productions")
            stat("\(productions.filter { $0.productionStatus == .released }.count)", "Released")
            stat("\(awards.count)", "Awards*")
        }
    }

    private func stat(_ v: String, _ l: String) -> some View {
        VStack(spacing: 2) {
            Text(v).font(ZMF.title(22)).foregroundStyle(.white)
            Text(l.uppercased()).font(ZMF.caps(9)).tracking(1.2).foregroundStyle(ZMF.muted)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 12)
        .background(ZMF.panel.opacity(0.7), in: RoundedRectangle(cornerRadius: 14))
    }

    private var departments: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Departments")
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                dept("Production Library", "books.vertical", ProductionLibraryView())
                dept("Model Manager", "cpu", ModelManagerView())
                dept("Capability Report", "checkmark.shield", CapabilityReportView())
                dept("Production Queue", "list.bullet.rectangle", JobQueueView())
                dept("Acting Academy", "graduationcap", AcademyHubView())
                dept("World Studio", "globe.europe.africa", WorldStudioView())
                dept("Wardrobe & Makeup", "tshirt", WardrobeView())
                dept("Audio Studio", "waveform.circle", AudioStudioView())
                dept("VFX & CGI Studio", "sparkles.tv", VFXStudioView())
                dept("Awards & Festivals", "trophy", AwardsView())
                dept("Production Calendar", "calendar", ProductionCalendarView())
                dept("Infinite Omniverse", "circle.hexagongrid", OmniverseHubView())
                dept("Autonomous Studio", "wand.and.stars", AutonomousStudioView())
                dept("Chemistry Engine", "person.2.wave.2", ChemistryView())
                dept("Settings & Privacy", "gearshape", SettingsView())
            }
        }
    }

    private func dept<V: View>(_ title: String, _ icon: String, _ dest: V) -> some View {
        NavigationLink { dest } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.title3).foregroundStyle(ZMF.gold).frame(width: 28)
                Text(title).font(ZMF.label(13)).foregroundStyle(.white).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(ZMF.panel.opacity(0.75), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(ZMF.gold.opacity(0.12)))
        }
    }
}
