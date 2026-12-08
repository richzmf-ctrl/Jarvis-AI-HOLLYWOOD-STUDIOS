import SwiftUI

@main
struct JarvisStudiosApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .tint(Theme.electric)
                .task { await model.launch() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { model.prepareForBackground() }
        }
    }
}
