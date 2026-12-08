import Foundation
import SwiftData

/// Current schema. Changes since 0.1.0 only ADD models and ADD properties with defaults, so SwiftData migrates
/// existing stores automatically (lightweight) and actors, careers and productions survive the update.
enum ZMFSchema {
    static let version = Schema.Version(0, 4, 0)
    static var models: [any PersistentModel.Type] {
        [Studio.self, DigitalActor.self, ConsentRecord.self, ActorReference.self, VoiceSample.self, CareerEvent.self, Award.self,
         Production.self, StoryCharacter.self, FilmClip.self, Episode.self, SceneItem.self, Shot.self, Take.self, ScreenplayRevision.self, CutVersion.self,
         SourceBook.self, Chapter.self, World.self, LocationItem.self, WardrobeItem.self, RenderJob.self, AudioAsset.self,
         // Infinite Omniverse
         OmniverseRecord.self, OmniUniverse.self, OmniSaga.self, OmniPhase.self, OmniCharacter.self, OmniRelationship.self,
         OmniLore.self, CanonicalEvent.self, OmniCrossover.self, ConnectionPlan.self, CanonConflict.self, CanonRevision.self]
    }
    static var schema: Schema { Schema(models, version: version) }
}

enum PersistenceController {
    static func makeContainer(inMemory: Bool = false) -> ModelContainer {
        if !inMemory { BackupService.applyPendingRestoreIfNeeded() }
        let schema = ZMFSchema.schema
        let config: ModelConfiguration
        if inMemory {
            config = ModelConfiguration("ZMFTest", schema: schema, isStoredInMemoryOnly: true)
        } else {
            // Cloud sync is disabled by default: data stays on this iPhone.
            config = ModelConfiguration("ZMFStudios", schema: schema, url: MediaStore.storeURL, cloudKitDatabase: .none)
        }
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            // Never destroy data: set the unreadable store aside (it stays in Files) and start a fresh one.
            if !inMemory { setAsideStore() }
            do { return try ModelContainer(for: schema, configurations: [config]) }
            catch { fatalError("Could not open the ZMF studio database: \(error)") }
        }
    }

    private static func setAsideStore() {
        let fm = FileManager.default
        let stamp = Int(Date().timeIntervalSince1970)
        for suffix in ["", "-shm", "-wal"] {
            let src = URL(fileURLWithPath: MediaStore.storeURL.path + suffix)
            guard fm.fileExists(atPath: src.path) else { continue }
            let dst = MediaStore.backups.appendingPathComponent("unopenable-\(stamp)-" + src.lastPathComponent)
            try? fm.moveItem(at: src, to: dst)
        }
    }
}
