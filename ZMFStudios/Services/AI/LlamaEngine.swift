import Foundation
#if canImport(llama)
import llama
#endif

/// The built-in screenwriter: a GGUF language model (Qwen3 4B Instruct) run by llama.cpp on the iPhone's GPU (Metal).
/// The GitHub Actions build copies the weights into ZMFStudios.app/BundledModels/LLM — the app never downloads anything.
struct LlamaEngine: LanguageEngine {
    let name: String
    let isGenerative = true
    /// 6,144-token context minus room for the answer, at ~3.5 characters per token.
    let promptBudgetCharacters = 11_000

    init() { name = LlamaRuntime.shared.displayName }

    static var modelURL: URL? {
        let folder = ModelRegistry.bundleRoot.appendingPathComponent(BundledModels.llmFolder, isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.first { $0.pathExtension.lowercased() == "gguf" }
    }

    static var isAvailable: Bool {
        #if canImport(llama)
        return modelURL != nil
        #else
        return false
        #endif
    }

    func generate(system: String, prompt: String, maxTokens: Int, temperature: Double) async throws -> String {
        try await LlamaRuntime.shared.generate(system: system, prompt: prompt, maxTokens: maxTokens, temperature: temperature)
    }
}

enum LlamaError: LocalizedError {
    case missingModel, loadFailed, contextFailed, tokenizeFailed, decodeFailed(Int32), notBuilt
    var errorDescription: String? {
        switch self {
        case .missingModel: return "The built-in language model is not inside this build."
        case .loadFailed: return "The language model could not be loaded (not enough free memory — close other apps and retry)."
        case .contextFailed: return "Could not create the language model context (memory)."
        case .tokenizeFailed: return "Could not tokenize the prompt."
        case .decodeFailed(let c): return "Language model decode failed (code \(c))."
        case .notBuilt: return "This build was compiled without llama.cpp."
        }
    }
}

/// Owns the model and context. All llama.cpp calls run on one serial thread; the model stays loaded between prompts
/// (screenplays make hundreds of calls) and is released when images or video need the memory.
final class LlamaRuntime: @unchecked Sendable {
    static let shared = LlamaRuntime()
    static let contextTokens: Int32 = 6144

    private let queue = DispatchQueue(label: "zmf.llama", qos: .userInitiated)
    private let lock = NSLock()
    private var _loaded = false
    private var cancelFlag = false

    var isLoaded: Bool { lock.lock(); defer { lock.unlock() }; return _loaded }

    var displayName: String {
        let file = LlamaEngine.modelURL?.deletingPathExtension().lastPathComponent ?? "Qwen3 4B Instruct"
        return "\(file) (built-in, llama.cpp)"
    }

    /// Stops the generation in progress (checked after every token).
    func cancel() { lock.lock(); cancelFlag = true; lock.unlock() }
    private var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelFlag }

    #if canImport(llama)
    private var model: OpaquePointer?
    private var ctx: OpaquePointer?
    private static var backendReady = false

    private func loadLocked() throws {
        if model != nil && ctx != nil { return }
        guard let url = LlamaEngine.modelURL else { throw LlamaError.missingModel }
        if !Self.backendReady { llama_backend_init(); Self.backendReady = true }
        var mp = llama_model_default_params()
        #if targetEnvironment(simulator)
        mp.n_gpu_layers = 0
        #else
        mp.n_gpu_layers = 999
        #endif
        mp.use_mmap = true
        guard let m = llama_model_load_from_file(url.path, mp) else { throw LlamaError.loadFailed }
        var cp = llama_context_default_params()
        cp.n_ctx = UInt32(Self.contextTokens)
        cp.n_batch = 512
        cp.n_ubatch = 512
        let cores = max(2, min(4, ProcessInfo.processInfo.activeProcessorCount - 2))
        cp.n_threads = Int32(cores)
        cp.n_threads_batch = Int32(cores)
        guard let c = llama_init_from_model(m, cp) else { llama_model_free(m); throw LlamaError.contextFailed }
        model = m; ctx = c
        lock.lock(); _loaded = true; lock.unlock()
    }

    /// Frees the model's memory once the current prompt (if any) has finished.
    func unload() {
        queue.async { [self] in
            if let c = self.ctx { llama_free(c) }
            if let m = self.model { llama_model_free(m) }
            self.ctx = nil; self.model = nil
            self.lock.lock(); self._loaded = false; self.lock.unlock()
        }
    }

    func generate(system: String, prompt: String, maxTokens: Int, temperature: Double) async throws -> String {
        lock.lock(); cancelFlag = false; lock.unlock()
        return try await withCheckedThrowingContinuation { cont in
            queue.async {
                do { cont.resume(returning: try self.run(system: system, prompt: prompt, maxTokens: maxTokens, temperature: temperature)) }
                catch { cont.resume(throwing: error) }
            }
        }
    }

    private func formatted(system: String, prompt: String) -> String {
        // Qwen chat format (ChatML). "/no_think" keeps hybrid-reasoning builds from emitting long <think> blocks.
        "<|im_start|>system\n\(system)<|im_end|>\n<|im_start|>user\n\(prompt) /no_think<|im_end|>\n<|im_start|>assistant\n"
    }

    private func run(system: String, prompt: String, maxTokens: Int, temperature: Double) throws -> String {
        try loadLocked()
        guard let model, let ctx, let vocab = llama_model_get_vocab(model) else { throw LlamaError.loadFailed }
        llama_memory_clear(llama_get_memory(ctx), true)

        let text = formatted(system: system, prompt: prompt)
        let utf8 = Array(text.utf8CString)
        var tokens = [llama_token](repeating: 0, count: utf8.count + 16)
        var n = llama_tokenize(vocab, text, Int32(utf8.count - 1), &tokens, Int32(tokens.count), true, true)
        if n < 0 {
            tokens = [llama_token](repeating: 0, count: Int(-n) + 16)
            n = llama_tokenize(vocab, text, Int32(utf8.count - 1), &tokens, Int32(tokens.count), true, true)
        }
        guard n > 0 else { throw LlamaError.tokenizeFailed }
        // Keep the prompt inside the context, leaving room for the answer.
        let room = Int(Self.contextTokens) - max(256, min(maxTokens, 2048)) - 8
        var promptTokens = Array(tokens.prefix(Int(n)))
        if promptTokens.count > room { promptTokens = Array(promptTokens.prefix(16)) + Array(promptTokens.suffix(room - 16)) }

        var i = 0
        while i < promptTokens.count {
            let count = min(512, promptTokens.count - i)
            var chunk = Array(promptTokens[i..<(i + count)])
            let rc = chunk.withUnsafeMutableBufferPointer { buf in llama_decode(ctx, llama_batch_get_one(buf.baseAddress, Int32(count))) }
            guard rc == 0 else { throw LlamaError.decodeFailed(rc) }
            i += count
        }

        let sparams = llama_sampler_chain_default_params()
        guard let smpl = llama_sampler_chain_init(sparams) else { throw LlamaError.contextFailed }
        defer { llama_sampler_free(smpl) }
        llama_sampler_chain_add(smpl, llama_sampler_init_penalties(256, 1.08, 0.0, 0.0))
        llama_sampler_chain_add(smpl, llama_sampler_init_top_k(40))
        llama_sampler_chain_add(smpl, llama_sampler_init_top_p(0.9, 1))
        llama_sampler_chain_add(smpl, llama_sampler_init_min_p(0.05, 1))
        llama_sampler_chain_add(smpl, llama_sampler_init_temp(Float(max(0.05, temperature))))
        llama_sampler_chain_add(smpl, llama_sampler_init_dist(UInt32.random(in: 1...UInt32.max)))

        var out = [UInt8]()
        var produced = 0
        let budget = Int(Self.contextTokens) - promptTokens.count - 4
        let limit = min(maxTokens, budget)
        var piece = [CChar](repeating: 0, count: 256)
        while produced < limit {
            if cancelled { break }
            var tok = llama_sampler_sample(smpl, ctx, -1)
            if llama_vocab_is_eog(vocab, tok) { break }
            let len = llama_token_to_piece(vocab, tok, &piece, Int32(piece.count), 0, false)
            if len > 0 { out.append(contentsOf: piece.prefix(Int(len)).map { UInt8(bitPattern: $0) }) }
            produced += 1
            let rc = llama_decode(ctx, llama_batch_get_one(&tok, 1))
            guard rc == 0 else { break }
        }
        let s = String(decoding: out, as: UTF8.self)
        return Self.clean(s)
    }
    #else
    func unload() {}
    func generate(system: String, prompt: String, maxTokens: Int, temperature: Double) async throws -> String { throw LlamaError.notBuilt }
    #endif

    /// Removes reasoning blocks and chat markers the model may emit.
    static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "(?s)<think>.*?</think>", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "<think>", with: "").replacingOccurrences(of: "</think>", with: "")
        t = t.replacingOccurrences(of: "<|im_end|>", with: "").replacingOccurrences(of: "<|endoftext|>", with: "")
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
