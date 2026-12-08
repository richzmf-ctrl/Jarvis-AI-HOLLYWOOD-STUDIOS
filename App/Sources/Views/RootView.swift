import SwiftUI

struct RootView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        TabView {
            NavigationStack { JarvisView() }.tabItem { Label("JARVIS", systemImage: "circle.hexagongrid.circle") }
            NavigationStack { ProductionsView() }.tabItem { Label("Productions", systemImage: "film.stack") }
            NavigationStack { CloneCinemaView() }.tabItem { Label("Clone Cinema", systemImage: "film") }
            NavigationStack { WritersRoomView() }.tabItem { Label("Writers' Room", systemImage: "text.book.closed") }
            NavigationStack { UpgradesView() }.tabItem { Label("Upgrades", systemImage: "arrow.up.circle") }
            NavigationStack { WorldsView() }.tabItem { Label("3D Previs", systemImage: "globe.americas") }
            NavigationStack { CloneStudioView() }.tabItem { Label("Actor Clones", systemImage: "figure.stand") }
            NavigationStack { PhotorealActorsView() }.tabItem { Label("AI Actors", systemImage: "person.crop.square.filled.and.at.rectangle") }
            NavigationStack { DigitalActorsView() }.tabItem { Label("Digital Actors", systemImage: "person.crop.rectangle.stack") }
            NavigationStack { VirtualSetsView() }.tabItem { Label("Virtual Sets", systemImage: "building.columns") }
            NavigationStack { CameraStudioView() }.tabItem { Label("Camera", systemImage: "video.circle") }
            NavigationStack { VFXView() }.tabItem { Label("VFX", systemImage: "wand.and.stars") }
            NavigationStack { EditingView() }.tabItem { Label("Editing", systemImage: "timeline.selection") }
            NavigationStack { SoundView() }.tabItem { Label("Sound", systemImage: "waveform") }
            NavigationStack { SkillForgeView() }.tabItem { Label("Skill Forge", systemImage: "hammer.circle") }
            NavigationStack { ExportsView() }.tabItem { Label("Exports", systemImage: "square.and.arrow.up.on.square") }
            NavigationStack { SettingsView() }.tabItem { Label("Settings", systemImage: "gearshape.2") }
        }
        .alert("JARVIS", isPresented: Binding(get: { model.lastError != nil }, set: { if !$0 { model.lastError = nil } })) {
            Button("OK") { model.lastError = nil }
        } message: { Text(model.lastError ?? "") }
    }
}
