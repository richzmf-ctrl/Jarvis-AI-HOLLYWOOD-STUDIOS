import SwiftUI
import SwiftData

@main
struct ZMFStudiosApp: App {
    let container: ModelContainer
    @State private var jarvis = JarvisDirector()

    init() {
        container = PersistenceController.makeContainer()
        AutonomousStudio.registerBackgroundTask()
        UITabBar.appearance().unselectedItemTintColor = UIColor.white.withAlphaComponent(0.45)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(jarvis)
                .preferredColorScheme(.dark)
                .tint(ZMF.gold)
                .task {
                    await jarvis.bootstrap(container: container)
                    OmniverseSeeder.ensureFounded(container.mainContext)
                    AutonomousStudio.shared.attach(container: container, jarvis: jarvis)
                }
        }
        .modelContainer(container)
    }
}

struct RootView: View {
    @Query private var studios: [Studio]
    @State private var tab = 0

    var body: some View {
        Group {
            if let studio = studios.first, studio.onboardingComplete {
                TabView(selection: $tab) {
                    NavigationStack { StudioHomeView() }
                        .tabItem { Label("Studio", systemImage: "building.columns") }.tag(0)
                    NavigationStack { TalentAgencyView() }
                        .tabItem { Label("Talent", systemImage: "person.2.crop.square.stack") }.tag(1)
                    NavigationStack { CreateProductionView() }
                        .tabItem { Label("Create", systemImage: "film.stack") }.tag(2)
                    NavigationStack { ProductionLibraryView() }
                        .tabItem { Label("Library", systemImage: "books.vertical") }.tag(3)
                    NavigationStack { ZMFPlusView() }
                        .tabItem { Label("ZMF+", systemImage: "play.tv") }.tag(4)
                }
            } else {
                OnboardingView()
            }
        }
    }
}
