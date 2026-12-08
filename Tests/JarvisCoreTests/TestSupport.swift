import Foundation
import XCTest
@testable import JarvisCore

enum Fixtures {
    static func url(_ name: String) -> URL { Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures")! }
    static func data(_ name: String) -> Data { try! Data(contentsOf: url(name)) }
    static var repoRoot: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() }
    static var productionContent: URL { repoRoot.appendingPathComponent("Productions/SynchronisedMotion-UnderTheMistletoe") }
}

func tempDir(_ name: String = "t") -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("jarvis-\(name)-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

func writeFile(_ dir: URL, _ name: String, bytes: Int) -> URL {
    let u = dir.appendingPathComponent(name)
    var d = Data(count: bytes); for i in 0..<bytes { d[i] = UInt8(truncatingIfNeeded: i &* 31 &+ name.count) }
    try! d.write(to: u)
    return u
}
