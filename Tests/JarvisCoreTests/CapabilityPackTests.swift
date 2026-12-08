import XCTest
@testable import JarvisCore

final class CapabilityPackTests: XCTestCase {
    var repoPacks: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("packs") }
    func tempDir() -> URL { let u = FileManager.default.temporaryDirectory.appendingPathComponent("packs-\(UUID().uuidString)"); return u }

    func testRepositoryCatalogInstallsWithVerifiedChecksums() throws {
        let catalog = try JSONDecoder().decode(PackCatalog.self, from: Data(contentsOf: repoPacks.appendingPathComponent("catalog.json")))
        let pack = try XCTUnwrap(catalog.packs.first)
        XCTAssertEqual(pack.files.count, 6)
        XCTAssertTrue(pack.files.allSatisfy { $0.url?.hasPrefix("https://raw.githubusercontent.com/") == true })
        let store = try ProjectStore()
        let mgr = PackManager(store: store, forge: SkillForge(store: store), root: tempDir(), appVersion: "0.2.0")
        // "Download" by mapping each URL to the repository file.
        try mgr.install(pack) { url in try Data(contentsOf: self.repoPacks.appendingPathComponent(pack.id).appendingPathComponent(url.lastPathComponent)) }
        XCTAssertTrue(try mgr.isInstalled(pack.id))
        XCTAssertEqual(try mgr.worldTemplates().count, 6)
        XCTAssertEqual(try mgr.template(for: "a volcano erupts near the explorers")?.title, "Volcano Eruption")
        XCTAssertNil(try mgr.template(for: "a quiet library"))
        try mgr.uninstall(pack.id)
        XCTAssertFalse(try mgr.isInstalled(pack.id))
    }

    func testTamperedOrIncompatiblePacksAreRejected() throws {
        let store = try ProjectStore(); let root = tempDir()
        let mgr = PackManager(store: store, forge: nil, root: root, appVersion: "0.2.0")
        let good = Data("{}".utf8)
        var pack = CapabilityPack(id: "p", version: "1", title: "t", summary: "", provides: ["x"], license: "", author: "", files: [
            PackFile(path: "a.json", url: "https://example.invalid/a.json", sha256: SHA256.hex(good), bytes: 2, role: .asset)])
        XCTAssertThrowsError(try mgr.install(pack) { _ in Data("{ }".utf8) }) { XCTAssertEqual($0 as? PackError, .checksumMismatch("a.json")) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("p").path), "nothing written on failure")
        pack.minAppVersion = "0.3.0"
        XCTAssertThrowsError(try mgr.install(pack) { _ in good }) { XCTAssertEqual($0 as? PackError, .appTooOld("0.3.0")) }
    }

    func testJarvisAuthorsNewAbilitiesAndAdvisesUpgrades() throws {
        let store = try ProjectStore()
        let mgr = PackManager(store: store, forge: nil, root: tempDir(), appVersion: "0.2.0")
        let r = WorldDirector.plan(prompt: "a glowing crystal cave on an alien world")
        try mgr.authorWorldTemplate(title: "Crystal Cave", keywords: ["crystal", "cave"], recipe: r)
        XCTAssertEqual(try mgr.template(for: "explore the crystal cave")?.recipe.terrain, .alien)
        let catalog = PackCatalog(schema: 1, packs: [CapabilityPack(id: "fx", version: "1", title: "", summary: "", provides: ["vfx.tornado"], license: "", author: "", files: [])])
        XCTAssertEqual(UpgradeAdvisor.resolve(capability: "vfx.tornado", forge: nil, catalog: catalog), .installPack("fx"))
        if case .needsHardware = UpgradeAdvisor.resolve(capability: "video.generate.photoreal.fullbody", forge: nil, catalog: catalog) {} else { XCTFail() }
        if case .needsAppUpdate = UpgradeAdvisor.resolve(capability: "camera.lidar.volumetric", forge: nil, catalog: catalog) {} else { XCTFail() }
    }
}
