import Foundation
import CoreML
import AVFoundation

public enum WanClipGenerationError: LocalizedError {
    case missingAssets([String])
    case invalidManifest(String)
    case thermalLimit
    case invalidFrameOutput
    case destinationExists
    public var errorDescription: String? {
        switch self {
        case .missingAssets(let names): return "Missing verified model resources: \(names.joined(separator: ", "))"
        case .invalidManifest(let detail): return "Invalid FastWan resources: \(detail)"
        case .thermalLimit: return "The device is too warm. Let it cool before resuming generation."
        case .invalidFrameOutput: return "The model did not return the expected complete video."
        case .destinationExists: return "A clip already exists at that location; it was not overwritten."
        }
    }
}

/// One serial queue, one pipeline at a time. The selected model is loaded only
/// after the Qwen analyzer has finished and released its own model objects.
public final class WanClipGenerator: @unchecked Sendable {
    private let modelRoot: URL
    private let queue = DispatchQueue(label: "com.memesnative.wan-generation", qos: .userInitiated)

    private final class Cancellation: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        func cancel() { lock.lock(); cancelled = true; lock.unlock() }
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    }

    public init(verifiedResourceRoot: URL) throws {
        let missing = Wan22Pipeline.missingResources(at: verifiedResourceRoot)
        guard missing.isEmpty else { throw WanClipGenerationError.missingAssets(missing) }
        guard let expected = WanRuntimeInstaller.pinnedResourceManifestSHA256,
              try ModelResourceManifest.fingerprint(root:verifiedResourceRoot) == expected else {
            throw WanClipGenerationError.invalidManifest("runtime distribution has not passed the pinned packaging gate")
        }
        guard try ModelResourceManifest.verify(root:verifiedResourceRoot) == expected else {
            throw WanClipGenerationError.invalidManifest("runtime manifest changed during verification")
        }
        func read(_ name: String) throws -> [String: Any] {
            guard let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: verifiedResourceRoot.appendingPathComponent(name))) as? [String: Any]
            else { throw WanClipGenerationError.invalidManifest(name) }
            return obj
        }
        let t5 = try read("t5_encoder.json"), sampler = try read("sampler.json")
        guard t5["layers"] as? Int == 24, t5["R"] as? Double == 1024,
              t5["S"] as? Int == 256, t5["dim"] as? Int == 4096,
              sampler["timesteps"] as? [Int] == [1000, 757, 522]
        else { throw WanClipGenerationError.invalidManifest("unexpected encoder or sampler shape") }
        let emb = try read("t5_embed.json")
        guard emb["vocab"] as? Int == 256384, emb["dim"] as? Int == 4096
        else { throw WanClipGenerationError.invalidManifest("unexpected text embedding shape") }
        modelRoot = verifiedResourceRoot
    }

    public func generate(prompt: String, seed: UInt32, output: URL,
                         progress: @escaping @Sendable (Wan22Pipeline.Phase) -> Void = { _ in }) async throws -> URL {
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw Wan22Pipeline.WanError.badInput("empty prompt") }
        let token = Cancellation()
        return try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    do {
                        let url = try autoreleasepool { try run(prompt: prompt, seed: seed, output: output, token: token, progress: progress) }
                        continuation.resume(returning: url)
                    } catch { continuation.resume(throwing: error) }
                }
            }
        }, onCancel: { token.cancel() })
    }

    private func tooWarm() -> Bool {
        switch ProcessInfo.processInfo.thermalState {
        case .serious, .critical: return true
        default: return false
        }
    }

    private func run(prompt: String, seed: UInt32, output: URL, token: Cancellation,
                     progress: @escaping @Sendable (Wan22Pipeline.Phase) -> Void) throws -> URL {
        if token.isCancelled { throw CancellationError() }
        if tooWarm() { throw WanClipGenerationError.thermalLimit }
        let fm = FileManager.default
        guard !fm.fileExists(atPath: output.path) else { throw WanClipGenerationError.destinationExists }
        try fm.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = output.deletingLastPathComponent().appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        defer { try? fm.removeItem(at: temp) }
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        let pipeline = try Wan22Pipeline(resourcesAt: modelRoot, configuration: config)
        // Limit concurrent resident models on memory-constrained phones.
        pipeline.prefetchStages = false
        let video: Wan22Pipeline.Video
        do {
            video = try pipeline.generate(prompt: prompt, seed: seed, isCancelled: { token.isCancelled || self.tooWarm() }, progress: progress)
        } catch {
            if token.isCancelled { throw CancellationError() }
            if tooWarm() { throw WanClipGenerationError.thermalLimit }
            throw error
        }
        guard video.width == Wan22Pipeline.width, video.height == Wan22Pipeline.height,
              video.frameCount == Wan22Pipeline.frameCount,
              video.frames.count == video.width * video.height * video.frameCount * 3
        else { throw WanClipGenerationError.invalidFrameOutput }
        if token.isCancelled { throw CancellationError() }
        try MP4VideoWriter.write(rgbFrames: video.frames, frameCount: video.frameCount,
                                 width: video.width, height: video.height, fps: Wan22Pipeline.fps, to: temp)
        if token.isCancelled { throw CancellationError() }
        try fm.moveItem(at: temp, to: output)
        return output
    }
}
