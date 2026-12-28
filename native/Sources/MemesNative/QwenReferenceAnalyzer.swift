import Foundation
import CoreGraphics
import CoreMLLLM
import Tokenizers

public enum QwenAnalysisError: LocalizedError {
    case unavailable(String)
    case invalidPrompt
    case emptyOutput
    public var errorDescription: String? {
        switch self {
        case .unavailable(let message): return message
        case .invalidPrompt: return "Invalid prompt or context limit exceeded."
        case .emptyOutput: return "The actual model returned no usable text."
        }
    }
}

/// Single-image native Qwen3-VL adapter. Use a separate call for each sampled
/// reference frame; vision features and KV state are never reused across uploads.
/// The selected model must include both the vision encoder and vision chunk;
/// never silently fall back to text-only or a canned caption.
public final class QwenReferenceAnalyzer {
    private let generator: Qwen3VL2BStatefulGenerator
    private let vision: Qwen3VL2BVisionEncoder
    private let tokenizer: any Tokenizer

    private init(generator: Qwen3VL2BStatefulGenerator,
                 vision: Qwen3VL2BVisionEncoder, tokenizer: any Tokenizer) {
        self.generator = generator
        self.vision = vision
        self.tokenizer = tokenizer
    }

    public static func load(modelDirectory: URL, tokenizerDirectory: URL) async throws -> QwenReferenceAnalyzer {
        let fm = FileManager.default
        let chunks = modelDirectory.appendingPathComponent("qwen3_vl_2b_stateful_chunks")
        let embed = chunks.appendingPathComponent("embed_weight.bin")
        guard fm.fileExists(atPath: embed.path),
              fm.fileExists(atPath: tokenizerDirectory.appendingPathComponent("tokenizer.json").path),
              fm.fileExists(atPath: tokenizerDirectory.appendingPathComponent("tokenizer_config.json").path)
        else { throw QwenAnalysisError.unavailable("Install the full Qwen3-VL model and local tokenizer first.") }
        let generator = Qwen3VL2BStatefulGenerator(cfg: .defaultFourChunk)
        generator.modelFolderOverride = modelDirectory
        try generator.load()
        guard generator.hasVisionChunk,
              let url = Qwen3VL2BVisionEncoder.resolveModel(folder: modelDirectory)
        else { throw QwenAnalysisError.unavailable("The Qwen3-VL image encoder or vision chunk is missing.") }
        let vision = Qwen3VL2BVisionEncoder()
        try vision.load(modelURL: url)
        let tokenizer = try await AutoTokenizer.from(modelFolder: tokenizerDirectory)
        return QwenReferenceAnalyzer(generator: generator, vision: vision, tokenizer: tokenizer)
    }

    /// Token IDs mirror the upstream Qwen3-VL single-image prompt layout.
    /// Input tokens are always explicitly based on the current question.
    public static func imagePromptIDs(question: String, imageTokenCount: Int,
                                      encode: (String) -> [Int32]) -> [Int32] {
        let start: Int32 = 151644, end: Int32 = 151645
        let visionStart: Int32 = 151652, visionEnd: Int32 = 151653, pad: Int32 = 151655
        var ids = [start]
        ids += encode("user")
        ids += encode("\n")
        ids.append(visionStart)
        ids += Array(repeating: pad, count: max(0, imageTokenCount))
        ids.append(visionEnd)
        ids += encode(question)
        ids.append(end)
        ids += encode("\n")
        ids.append(start)
        ids += encode("assistant")
        ids += encode("\n")
        return ids
    }

    /// Diagnostic text-only control on exactly the same stateful weights.
    /// This is not a fallback for a failed vision request.
    public func answerText(_ question: String, maxTokens: Int = 24) async throws -> String {
        guard !question.isEmpty, maxTokens > 0 else { throw QwenAnalysisError.invalidPrompt }
        generator.resetPersistedState()
        defer { generator.resetPersistedState() }
        let encode: (String) -> [Int32] = { self.tokenizer.encode(text: $0).map { Int32($0) } }
        var ids: [Int32] = [151644]
        ids += encode("user")
        ids += encode("\n")
        ids += encode(question)
        ids.append(151645)
        ids += encode("\n")
        ids.append(151644)
        ids += encode("assistant")
        ids += encode("\n")
        let remaining = 2048 - ids.count - 1
        guard remaining > 0 else { throw QwenAnalysisError.invalidPrompt }
        var eos: Set<Int32> = [151643, 151644, 151645]
        if let value = tokenizer.eosTokenId { eos.insert(Int32(value)) }
        let tokens = try await generator.generate(inputIds: ids,
            maxNewTokens: min(maxTokens, remaining), eosTokenIds: eos)
        let result = tokenizer.decode(tokens: tokens.prefix(while: { !eos.contains($0) }).map(Int.init))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { throw QwenAnalysisError.emptyOutput }
        return result
    }

    /// No caching across images; keep inference serial. Caller handles cancellation
    /// before and after a model call; upstream generation has no guaranteed hard stop.
    public func analyze(_ image: CGImage, question: String, maxTokens: Int = 120) async throws -> String {
        guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, maxTokens > 0
        else { throw QwenAnalysisError.invalidPrompt }
        generator.resetPersistedState()
        defer { generator.resetPersistedState() }
        try Task.checkCancellation()
        let features = try await vision.encode(image)
        guard features.count == 196 else {
            throw QwenAnalysisError.unavailable("Unexpected visual-token count: \(features.count).")
        }
        let ids = Self.imagePromptIDs(question: question, imageTokenCount: features.count) {
            tokenizer.encode(text: $0).map { Int32($0) }
        }
        let remaining = 2048 - ids.count - 1
        guard remaining > 0 else { throw QwenAnalysisError.invalidPrompt }
        var eos: Set<Int32> = [151643, 151644, 151645]
        if let value = tokenizer.eosTokenId { eos.insert(Int32(value)) }
        let output = try await generator.generate(
            inputIds: ids, maxNewTokens: min(maxTokens, remaining),
            eosTokenIds: eos, visionFeatures: features)
        try Task.checkCancellation()
        let clean = output.prefix(while: { !eos.contains($0) }).map { Int($0) }
        let text = tokenizer.decode(tokens: clean).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw QwenAnalysisError.emptyOutput }
        return text
    }
}
