import XCTest
@testable import JarvisCore

final class PlatformTests: XCTestCase {
    func testNetworkGateIsOfflineByDefaultAndNeverAdmitsCloudAI() throws {
        let store = try ProjectStore()
        let gate = NetworkGate(store: store)
        XCTAssertEqual(gate.evaluate(host: "api.openai.com", purpose: .authorisedDownload), .denied("offline production mode: external network disabled"))
        gate.setAirplaneMode(false)
        if case .allowed = gate.evaluate(host: "huggingface.co", purpose: .authorisedDownload) { XCTFail("needs explicit authorisation") }
        gate.authoriseDownload(host: "huggingface.co")
        XCTAssertEqual(gate.evaluate(host: "huggingface.co", purpose: .authorisedDownload), .allowed)
        if case .allowed = gate.evaluate(host: "huggingface.co", purpose: .companionProcessing) { XCTFail("purpose-scoped") }
        XCTAssertThrowsError(try gate.pairCompanion(host: "example.com"))
        try gate.pairCompanion(host: "192.168.1.20")
        gate.setAirplaneMode(true)
        XCTAssertEqual(gate.evaluate(host: "192.168.1.20", purpose: .companionProcessing), .allowed, "LAN companion works in airplane mode (local Wi-Fi)")
        if case .allowed = gate.evaluate(host: "10.0.0.9", purpose: .companionProcessing) { XCTFail("unpaired") }
        XCTAssertEqual(try gate.allowedHostsLog().sorted(), ["192.168.1.20", "huggingface.co"])
        XCTAssertTrue(NetworkGate.isPrivateHost("172.20.1.1")); XCTAssertFalse(NetworkGate.isPrivateHost("172.40.1.1"))
    }

    func testCompanionLLMRefusesUnpairedHostWithoutConnecting() async {
        let gate = NetworkGate(store: nil)
        let llm = CompanionLLM(host: "203.0.113.5", gate: gate)
        do { _ = try await llm.complete(system: "", prompt: "hi", maxTokens: 5); XCTFail() }
        catch { XCTAssertTrue("\(error)".contains("denied")) }
    }

    func testHardwareAwareModelSelection() throws {
        let reg = ModelRegistry(modelsDirectory: tempDir("models"))
        let phone = HardwareProfile.iPhone16Pro
        XCTAssertEqual(reg.select(task: .subjectSegmentation, hardware: phone, mode: .cinematic)?.id, "apple.vision.foreground-instance-mask")
        XCTAssertEqual(reg.select(task: .subjectSegmentation, hardware: phone, mode: .eco)?.id, "apple.vision.person-segmentation")
        XCTAssertEqual(reg.select(task: .languageModel, hardware: phone, mode: .studio)?.id, "apple.foundation-models.system")
        var old = phone; old.supportsAppleIntelligence = false
        XCTAssertNil(reg.select(task: .languageModel, hardware: old, mode: .studio), "no LLM installed → honest nil")
        var hot = phone; hot.thermalState = .critical
        XCTAssertEqual(hot.effectiveMode(requested: .cinematic), .eco)
        XCTAssertNil(reg.select(task: .videoGeneration, hardware: phone, mode: .cinematic), "no video generation model claimed")
    }

    func testOfflineModelInstallVerifiesHash() throws {
        let dir = tempDir("modelinstall")
        let reg = ModelRegistry(modelsDirectory: dir.appendingPathComponent("models"))
        let weights = writeFile(dir, "qwen.gguf", bytes: 3 << 20)
        XCTAssertThrowsError(try reg.installFromFile(modelID: "gguf.qwen2.5-1.5b-instruct-q4km", file: weights)) { XCTAssertEqual($0 as? ModelInstallError, .missingHash) }
        XCTAssertThrowsError(try reg.installFromFile(modelID: "gguf.qwen2.5-1.5b-instruct-q4km", file: weights, expectedSHA256: String(repeating: "0", count: 64)))
        let hash = try SHA256.hexOfFile(at: weights)
        XCTAssertEqual(hash, SHA256.hex(try Data(contentsOf: weights)), "streaming hash equals one-shot hash")
        try reg.installFromFile(modelID: "gguf.qwen2.5-1.5b-instruct-q4km", file: weights, expectedSHA256: hash)
        let phone = HardwareProfile.iPhone16Pro
        var noAI = phone; noAI.supportsAppleIntelligence = false
        XCTAssertEqual(reg.select(task: .languageModel, hardware: noAI, mode: .eco)?.id, "gguf.qwen2.5-1.5b-instruct-q4km")
        // Survives restart.
        XCTAssertNotNil(ModelRegistry(modelsDirectory: dir.appendingPathComponent("models")).installedURL("gguf.qwen2.5-1.5b-instruct-q4km"))
    }

    func testConsentRules() {
        let fictional = ConsentRecord(subject: .fictional)
        XCTAssertTrue(fictional.permits(likeness: true, voice: true, projectID: "p"))
        var real = ConsentRecord(subject: .consentingPerson, personName: "A Friend", coversLikeness: true, coversVoice: false, permittedProjects: ["p"])
        XCTAssertFalse(real.permits(likeness: true, voice: false, projectID: "p"), "no evidence yet")
        real.evidenceAssetID = "ast_1"; real.grantedOn = Date()
        XCTAssertTrue(real.permits(likeness: true, voice: false, projectID: "p"))
        XCTAssertFalse(real.permits(likeness: true, voice: true, projectID: "p"))
        XCTAssertFalse(real.permits(likeness: true, voice: false, projectID: "other"))
        let actor = DigitalActor(projectID: "p", actorName: "X", referenceImageAssetIDs: (1...6).map { "i\($0)" }, voiceSampleAssetIDs: ["v"], consent: real)
        XCTAssertEqual(Set(actor.validate()), [.tooManyReferenceImages, .voiceNotConsented])
    }
}
