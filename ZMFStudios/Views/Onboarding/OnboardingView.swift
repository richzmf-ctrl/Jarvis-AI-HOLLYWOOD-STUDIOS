import SwiftUI
import SwiftData

struct OnboardingView: View {
    @Environment(\.modelContext) private var context
    @Environment(JarvisDirector.self) private var jarvis
    @Query private var studios: [Studio]
    @State private var phase = 0
    @State private var lineIndex = 0
    @State private var studioName = "ZMF Hollywood Studios"
    @State private var founder = ""
    @State private var logo = "star.circle.fill"
    @State private var genres: Set<String> = ["Drama", "Romance", "Sports"]
    @State private var installDemo = true

    static let lines = ["Every legend begins with a first scene.", "Build your cast. Create your worlds. Make cinematic history.", "Welcome to ZMF Hollywood Studios."]
    static let allGenres = ["Drama", "Romance", "Sports", "Comedy", "Thriller", "Action", "Mystery", "Holiday", "Coming-of-Age", "Period", "Sci-Fi Drama", "Family"]
    static let logos = ["star.circle.fill", "film.circle.fill", "crown.fill", "sparkles", "camera.aperture", "theatermasks.fill", "laurel.leading", "building.columns.fill"]

    var body: some View {
        ZStack {
            CinematicBackground()
            if phase == 0 { intro } else { setup }
        }
        .preferredColorScheme(.dark)
    }

    private var intro: some View {
        VStack(spacing: 28) {
            Spacer()
            Image(systemName: "star.fill").font(.system(size: 44)).foregroundStyle(ZMF.goldGradient)
            Text(Self.lines[lineIndex])
                .font(ZMF.title(26)).multilineTextAlignment(.center).foregroundStyle(ZMF.ivory)
                .padding(.horizontal, 32)
                .id(lineIndex)
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
            Spacer()
            Button(lineIndex < Self.lines.count - 1 ? "Continue" : "Establish Your Studio") {
                Haptics.tap()
                withAnimation(.easeInOut(duration: 0.8)) {
                    if lineIndex < Self.lines.count - 1 { lineIndex += 1 } else { phase = 1 }
                }
            }
            .buttonStyle(GoldButtonStyle()).padding(.horizontal, 40).padding(.bottom, 40)
        }
        .task {
            for i in 1..<Self.lines.count {
                try? await Task.sleep(nanoseconds: 2_800_000_000)
                guard phase == 0, lineIndex == i - 1 else { return }
                withAnimation(.easeInOut(duration: 0.8)) { lineIndex = i }
            }
        }
    }

    private var setup: some View {
        ScrollView {
            VStack(spacing: 18) {
                Text("ESTABLISH YOUR STUDIO").font(ZMF.caps(13)).tracking(3).foregroundStyle(ZMF.gold).padding(.top, 30)
                GlassCard {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: "Studio")
                        TextField("Studio name", text: $studioName).textFieldStyle(.roundedBorder)
                        TextField("Founder (you)", text: $founder).textFieldStyle(.roundedBorder)
                        SectionHeader(title: "Logo")
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
                            ForEach(Self.logos, id: \.self) { s in
                                Image(systemName: s).font(.title2)
                                    .frame(width: 56, height: 56)
                                    .foregroundStyle(logo == s ? Color.black : ZMF.gold)
                                    .background(logo == s ? AnyShapeStyle(ZMF.goldGradient) : AnyShapeStyle(ZMF.panel), in: RoundedRectangle(cornerRadius: 12))
                                    .onTapGesture { logo = s; Haptics.tap() }
                            }
                        }
                    }
                }
                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Preferred genres", subtitle: "Live action only in V0.2.0")
                        FlowChips(options: Self.allGenres, selection: $genres)
                    }
                }
                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "J.A.R.V.I.S. capability check", subtitle: "Everything runs on this iPhone")
                        ForEach(jarvis.models.capabilityReport().prefix(5)) { c in
                            HStack(alignment: .top) {
                                VStack(alignment: .leading) {
                                    Text(c.category.rawValue).font(ZMF.label(13)).foregroundStyle(.white)
                                    Text(c.explanation).font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                                }
                                Spacer()
                                CapabilityBadge(status: c.status)
                            }
                        }
                        Text("Video generation at the quality of a cloud trailer is not available on-device. ZMF tells you honestly what each department can do.")
                            .font(ZMF.label(11)).foregroundStyle(ZMF.warning)
                    }
                }
                GlassCard {
                    Toggle(isOn: $installDemo) {
                        VStack(alignment: .leading) {
                            Text("Install demo: Synchronised Motion — Season 1").foregroundStyle(.white)
                            Text("Original demo template with editable Beau & Oliver placeholders").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                        }
                    }.tint(ZMF.gold)
                }
                Button("Open the Studio Gates") { create() }
                    .buttonStyle(GoldButtonStyle())
                    .disabled(studioName.trimmingCharacters(in: .whitespaces).isEmpty)
                    .padding(.bottom, 40)
            }
            .padding(.horizontal)
        }
    }

    private func create() {
        let s = studios.first ?? Studio(name: studioName, founderName: founder)
        s.name = studioName
        s.founderName = founder.isEmpty ? "Founder" : founder
        s.logoSymbol = logo
        s.preferredGenres = Array(genres).sorted()
        s.onboardingComplete = true
        s.xp += 25
        if studios.isEmpty { context.insert(s) }
        DemoCast.install(context: context)
        if installDemo { _ = DemoContent.installSynchronisedMotion(context: context) }
        try? context.save()
        Haptics.success()
        jarvis.say("Studio \(studioName) established. First task: create your first digital actor in the Talent Agency.")
    }
}

struct FlowChips: View {
    let options: [String]
    @Binding var selection: Set<String>
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
            ForEach(options, id: \.self) { o in
                let on = selection.contains(o)
                Text(o).font(ZMF.label(12))
                    .padding(.vertical, 8).frame(maxWidth: .infinity)
                    .foregroundStyle(on ? Color.black : .white)
                    .background(on ? AnyShapeStyle(ZMF.goldGradient) : AnyShapeStyle(ZMF.panel), in: Capsule())
                    .onTapGesture { if on { selection.remove(o) } else { selection.insert(o) }; Haptics.tap() }
            }
        }
    }
}
