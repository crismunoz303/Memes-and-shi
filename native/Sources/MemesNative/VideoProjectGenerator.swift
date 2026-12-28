import Foundation
import CryptoKit

public enum VideoProjectError: LocalizedError {
    case referenceChanged
    case invalidPlan
    case insufficientStorage
    case duplicateOutput
    case duplicateVisualOutput
    case outputExists
    case checkpointMismatch
    public var errorDescription: String? {
        switch self {
        case .referenceChanged: return "The reference file changed; import it again before generating."
        case .invalidPlan: return "The reference plan does not cover the entire video with three variants."
        case .insufficientStorage: return "Free storage is too low for local video generation."
        case .duplicateOutput: return "Two generated outputs were identical; tap Generate to retry the affected variant."
        case .duplicateVisualOutput: return "Decoded video samples were nearly identical to the reference or another variant. Tap Generate to retry the affected variant."
        case .outputExists: return "The chosen output folder already exists."
        case .checkpointMismatch: return "Saved progress belongs to a different reference, model or storyboard."
        }
    }
}

/// Model execution takes place sequentially. On success, exactly three MP4
/// exports appear together. No placeholder or previous project is returned
/// if inference or export fails.
public enum VideoProjectGenerator {
    public enum Progress: Sendable {
        case analyzing
        case generating(variant: Int, segment: Int, segments: Int, phase: Wan22Pipeline.Phase)
        case assembling(variant: Int)
    }

    /// Recover only the three original, hash-verified completed exports.
    public static func recoverCompleted(reference: ImportedVideoReference, outputDirectory: URL) async throws -> [URL] {
        try await CompletedVideoReceipt.verify(reference: reference, directory: outputDirectory)
    }

    public static func create(reference: ImportedVideoReference,
                              qwenModel: URL, qwenTokenizer: URL, wanModels: URL,
                              transcriptBySegment: [Int: String] = [:],
                              outputDirectory: URL,
                              progress: @escaping @Sendable (Progress) -> Void = { _ in }) async throws -> [URL] {
        let directory = RenderCheckpoint.directory(for: outputDirectory)
        if let prior = try RenderCheckpoint.load(directory: directory) {
            try prior.validate(reference: reference.sha256, models: ModelResourceManifest.fingerprint(root: wanModels), plans: prior.plans)
            return try await render(reference: reference, plans: prior.plans, wanModels: wanModels, outputDirectory: outputDirectory, progress: progress)
        }
        progress(.analyzing)
        try QwenAssetVerifier.verify(modelDirectory: qwenModel, tokenizerDirectory: qwenTokenizer)
        // This scope ends before initializing the video generator. Qwen and
        // Wan model objects must not be kept resident simultaneously.
        let plans: [SegmentVisualPlan]
        do {
            let analyzer = try await QwenReferenceAnalyzer.load(modelDirectory: qwenModel, tokenizerDirectory: qwenTokenizer)
            let diagnostic = try await QwenHealthCheck.run(analyzer: analyzer)
            guard diagnostic.passed else {
                throw QwenAnalysisError.unavailable("Local model failed its text and image quality checks. No videos generated. Text: \(diagnostic.textResponse); red: \(diagnostic.redResponse); blue: \(diagnostic.blueResponse).")
            }
            plans = try await ReferenceStoryboard.create(reference: reference, analyzer: analyzer,
                                                         transcriptBySegment: transcriptBySegment)
        }
        try Task.checkCancellation()
        return try await render(reference: reference, plans: plans, wanModels: wanModels,
                                outputDirectory: outputDirectory, progress: progress)
    }

    public static func render(reference: ImportedVideoReference, plans: [SegmentVisualPlan],
                              wanModels: URL, outputDirectory: URL,
                              progress: @escaping @Sendable (Progress) -> Void = { _ in }) async throws -> [URL] {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: outputDirectory.path) else { throw VideoProjectError.outputExists }
        guard plans.count == reference.timeline.segments.count,
              zip(plans, reference.timeline.segments).allSatisfy({ pair in
                  pair.0.segment == pair.1.index && pair.0.visualPrompts.count == 3 &&
                  Set(pair.0.visualPrompts).count == 3
              }) else { throw VideoProjectError.invalidPlan }
        let current = try await ImportedVideoReference.inspect(url: reference.url)
        guard current.sha256 == reference.sha256 else { throw VideoProjectError.referenceChanged }
        let parent = outputDirectory.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        // Require measured free capacity; 24 GB is an initial conservative
        // allowance for upstream's reported ~21 GB first-run model cache,
        // plus estimated clip/export space. Actual iPhone testing is required.
        let needed = 24_000_000_000.0 + Double(reference.timeline.segments.count) * 3 * 8_000_000.0
        if let free = try parent.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
           Double(free) < needed { throw VideoProjectError.insufficientStorage }
        let work = RenderCheckpoint.directory(for: outputDirectory)
        let finalStaging = work.appendingPathComponent("finished", isDirectory: true)
        let modelFingerprint = try ModelResourceManifest.fingerprint(root: wanModels)
        var checkpoint = try RenderCheckpoint.load(directory: work) ?? .fresh(reference: reference.sha256, models: modelFingerprint, plans: plans)
        try checkpoint.validate(reference: reference.sha256, models: modelFingerprint, plans: plans)
        try checkpoint.save(directory: work)
        try fm.createDirectory(at: finalStaging, withIntermediateDirectories: true)
        let generator = try WanClipGenerator(verifiedResourceRoot: wanModels)
        var completed: [URL] = []
        var hashes = Set<String>()
        var visualEvidence = [try await VideoVisualEvidence.inspect(reference.url)]
        for variant in 0..<3 {
            let output = finalStaging.appendingPathComponent("Variant-\(variant + 1).mp4")
            let variantKey = String(variant)
            if let expected = checkpoint.variants[variantKey], fm.fileExists(atPath: output.path),
               try ModelResourceManifest.digest(output) == expected {
                let visual = try await VideoVisualEvidence.inspect(output)
                if visualEvidence.contains(where:{ $0.matches(visual) }) || !hashes.insert(expected).inserted {
                    checkpoint.resetVariant(variant)
                    try checkpoint.save(directory:work)
                    throw VideoProjectError.duplicateVisualOutput
                }
                visualEvidence.append(visual)
                completed.append(output)
                continue
            }
            if fm.fileExists(atPath: output.path) { try fm.removeItem(at: output) }
            checkpoint.variants.removeValue(forKey: variantKey)
            var clips: [URL] = []
            for plan in plans {
                try Task.checkCancellation()
                let name = "clip-\(variant)-\(plan.segment).mp4"
                let dest = work.appendingPathComponent(name)
                if let expected = checkpoint.clips[name], fm.fileExists(atPath: dest.path),
                   try ModelResourceManifest.digest(dest) == expected {
                    clips.append(dest)
                    continue
                }
                if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                checkpoint.clips.removeValue(forKey: name)
                let clip = try await generator.generate(prompt: plan.visualPrompts[variant],
                    seed: checkpoint.seeds[variant][plan.segment], output: dest) { phase in
                        progress(.generating(variant: variant + 1, segment: plan.segment + 1,
                                             segments: plans.count, phase: phase))
                    }
                checkpoint.clips[name] = try ModelResourceManifest.digest(clip)
                try checkpoint.save(directory: work)
                clips.append(clip)
            }
            progress(.assembling(variant: variant + 1))
            try await GeneratedVideoAssembler.assemble(reference: reference.url, generatedClips: clips, output: output)
            let generated = try await ImportedVideoReference.inspect(url: output)
            let visual = try await VideoVisualEvidence.inspect(output)
            if visualEvidence.contains(where:{ $0.matches(visual) }) || !hashes.insert(generated.sha256).inserted {
                // Only the failed app-owned variant is invalidated. A later
                // explicit retry uses new seeds rather than returning repeats.
                checkpoint.resetVariant(variant)
                try checkpoint.save(directory:work)
                throw VideoProjectError.duplicateVisualOutput
            }
            visualEvidence.append(visual)
            checkpoint.variants[variantKey] = generated.sha256
            try checkpoint.save(directory: work)
            completed.append(output)
            // Variant receipt has been persisted; only its own clips can now be removed.
            for clip in clips {
                try? fm.removeItem(at: clip)
                checkpoint.clips.removeValue(forKey: clip.lastPathComponent)
            }
            try checkpoint.save(directory: work)
        }
        let after = try await ImportedVideoReference.inspect(url: reference.url)
        guard after.sha256 == reference.sha256 else { throw VideoProjectError.referenceChanged }
        try Task.checkCancellation()
        let receipt = try CompletedVideoReceipt.make(reference: reference, checkpoint: checkpoint)
        try receipt.write(to: finalStaging)
        try fm.moveItem(at: finalStaging, to: outputDirectory)
        try? fm.removeItem(at: work)
        return completed.map { outputDirectory.appendingPathComponent($0.lastPathComponent) }
    }
}
