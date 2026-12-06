import XCTest
@testable import JarvisCore

final class StorageTests: XCTestCase {
    func testCreateAndReopenProject() throws {
        let dir = tempDir("store")
        let id: String
        do {
            let store = try ProjectStore(rootDirectory: dir)
            let p = Project(title: "Test Film", format: .featureFilm, genre: "drama")
            try store.save(p); id = p.id
            var p2 = p; p2.logline = "changed"; try store.save(p2)
            XCTAssertEqual(try store.historyCount(id: id), 1)
        }
        let reopened = try ProjectStore(rootDirectory: dir)
        let p = try XCTUnwrap(reopened.fetch(Project.self, id: id))
        XCTAssertEqual(p.title, "Test Film")
        XCTAssertEqual(p.logline, "changed")
        XCTAssertEqual(try reopened.projects().count, 1)
    }

    func testSourceDocumentsAreImmutable() throws {
        let store = try ProjectStore()
        let doc = try store.importSource(projectID: "p", filename: "a.txt", format: "txt", content: Data("hello".utf8), extractedText: "hello")
        XCTAssertThrowsError(try store.db.run("UPDATE source_documents SET extracted_text='x' WHERE id=?", [.text(doc.id)]))
        XCTAssertThrowsError(try store.db.run("DELETE FROM source_documents WHERE id=?", [.text(doc.id)]))
        XCTAssertEqual(try store.sourceDocuments(projectID: "p").first?.extractedText, "hello")
        // Re-importing identical bytes is deduplicated, not overwritten.
        let again = try store.importSource(projectID: "p", filename: "b.txt", format: "txt", content: Data("hello".utf8), extractedText: "hello")
        XCTAssertEqual(again.id, doc.id)
    }

    func testIngestFileCopiesWithoutModifyingOriginal() throws {
        let dir = tempDir("ingest")
        let store = try ProjectStore(rootDirectory: dir.appendingPathComponent("db"))
        let src = writeFile(dir, "take.mov", bytes: 4096)
        let before = try Data(contentsOf: src)
        let a = try store.ingestFile(projectID: "p", at: src, kind: .video)
        XCTAssertEqual(try Data(contentsOf: src), before)
        XCTAssertEqual(try Data(contentsOf: store.url(for: a)), before)
        XCTAssertEqual(a.sha256, SHA256.hex(before))
    }

    func testBackup() throws {
        let dir = tempDir("backup")
        let store = try ProjectStore(rootDirectory: dir.appendingPathComponent("db"))
        try store.save(Project(title: "Backed", format: .shortFilm, genre: "x"))
        let b = dir.appendingPathComponent("backup.sqlite")
        try store.backup(to: b)
        let db = try Database(path: b.path)
        XCTAssertEqual(try db.query("SELECT COUNT(*) AS n FROM records WHERE kind='project'").first?["n"]?.intValue, 1)
    }

    func testSHA256KnownVectors() {
        XCTAssertEqual(SHA256.hex(Data()), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(SHA256.hex("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(SHA256.hex(String(repeating: "a", count: 1000)), "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
        XCTAssertEqual(SHA256.hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
                       "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
    }
}
