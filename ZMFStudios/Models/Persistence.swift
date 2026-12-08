import Foundation
import SwiftData

enum SchemaV1: VersionedSchema {
    static var versionIdentifier = Schema.Version(0, 1, 0)
    static var models: [any PersistentModel.Type] {
        [Studio.self, DigitalActor.self, ConsentRecord.self, ActorReference.self, VoiceSample.self, CareerEvent.self, Award.self,
         Production.self, StoryCharacter.self, Episode.self, SceneItem.self, Shot.self, Take.self, ScreenplayRevision.self, CutVersion.self,
         SourceBook.self, Chapter.self, World.self, LocationItem.self, WardrobeItem.self, RenderJob.self, AudioAsset.self]
    }
}

/// Future schema versions append stages here so actors, careers and productions survive updates.
enum ZMFMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}

enum PersistenceController {
    static func makeContainer(inMemory: Bool = false) -> ModelContainer {
        if !inMemory { BackupService.applyPendingRestoreIfNeeded() }
        let schema = Schema(versionedSchema: SchemaV1.self)
        let config: ModelConfiguration
        if inMemory {
            config = ModelConfiguration("ZMFTest", schema: schema, isStoredInMemoryOnly: true)
        } else {
            // Cloud sync is disabled by default: data stays on this iPhone.
            config = ModelConfiguration("ZMFStudios", schema: schema, url: MediaStore.storeURL, cloudKitDatabase: .none)
        }
        do {
            return try ModelContainer(for: schema, migrationPlan: ZMFMigrationPlan.self, configurations: [config])
        } catch {
            fatalError("Could not open the ZMF studio database: \(error)")
        }
    }
}
