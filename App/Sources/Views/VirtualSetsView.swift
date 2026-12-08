import SwiftUI
import PhotosUI
import JarvisCore

struct VirtualSetsView: View {
    @EnvironmentObject var model: AppModel
    @State private var sets: [VirtualSet] = []
    @State private var newName = ""
    static let library = ["University campus", "Swimming pool", "Locker room", "Dormitory", "Apartment", "Mansion", "Christmas village",
                          "Snow-covered street", "Coffee shop", "Restaurant", "Hospital", "Airport", "Fantasy environment", "Historical location", "Fictional city"]

    var body: some View {
        ScreenScaffold(title: "Virtual Sets") {
            Card(title: "Set library") {
                Text("Plates are photos or video you capture or import. Composites place your segmented performance into the set with colour matching and contact shadows. Day/night, seasonal and snow variants are stored per set.").font(.caption).foregroundStyle(.secondary)
                HStack {
                    TextField("New set name", text: $newName).textFieldStyle(.roundedBorder)
                    Menu("Template") { ForEach(Self.library, id: \.self) { n in Button(n) { newName = n } } }
                    Button("Add") {
                        guard let p = model.selectedProjectID, !newName.isEmpty else { return }
                        try? model.store.save(VirtualSet(projectID: p, name: newName.uppercased(), category: "custom")); newName = ""; reload()
                    }
                }
            }
            ForEach(sets) { s in SetCard(set: s, reload: reload) }
        }.onAppear(perform: reload)
    }
    private func reload() { sets = (try? model.store.all(VirtualSet.self)) ?? [] }
}

struct SetCard: View {
    @EnvironmentObject var model: AppModel
    let set: VirtualSet
    var reload: () -> Void
    @State private var pick: PhotosPickerItem?
    @State private var variant = "day"
    var body: some View {
        Card(title: set.category) {
            Text(set.name).font(.headline)
            if let id = set.backgroundAssetIDs.first, let a = try? model.store.fetch(MediaAsset.self, id: id), let url = try? model.store.url(for: a),
               let img = UIImage(contentsOfFile: url.path) {
                Image(uiImage: img).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10))
            } else { Text("No plate yet").font(.caption).foregroundStyle(.secondary) }
            Text("Variants: " + (set.variants.keys.sorted().joined(separator: ", ").isEmpty ? "none" : set.variants.keys.sorted().joined(separator: ", "))).font(.caption)
            if !set.geographyNotes.isEmpty { Text(set.geographyNotes).font(.caption2).foregroundStyle(.secondary) }
            HStack {
                Picker("Variant", selection: $variant) { ForEach(["day", "night", "christmas-day", "christmas-night", "snow"], id: \.self) { Text($0) } }.pickerStyle(.menu)
                PhotosPicker("Import plate", selection: $pick, matching: .images)
            }
        }
        .onChange(of: pick) { _, item in
            guard let item else { return }
            Task {
                if let a = try? await AssetImport.image(item, project: set.projectID, store: model.store, kind: .environment, tags: ["plate", set.name, variant]) {
                    var s = set; s.backgroundAssetIDs.insert(a.id, at: 0); s.variants[variant] = a.id
                    try? model.store.save(s); reload()
                }
            }
        }
    }
}
