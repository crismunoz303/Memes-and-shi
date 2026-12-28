import Foundation
import CryptoKit

public enum VideoProjectError: LocalizedError {
    case referenceChanged
    case invalidPlan
    case insufficientStorage
    case duplicateOutput
    case outputExists
    public var errorDescription: String? {
        switch self {
        case .referenceChanged: return "The reference file changed; import it again before generating."
        case .invalidPlan: return "The reference plan does not cover the entire video with three variants."
        case .insufficientStorage: return "Free storage is too low for local video generation."
        case .duplicateOutput: return "Two generated outputs were identical; the project was not marked complete."
        case .outputExists: return "The chosen output folder already exists."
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

    public static func create(reference: ImportedVideoReference,
                              qwenModel: URL, qwenTokenizer: URL, wanModels: URL,
                              transcriptBySegment: [Int: String] = [:],
                              outputDirectory: URL,
                              progress: @escaping @Sendable (Progress) -> Void = { _ in }) async throws -> [URL] {
        progress(.analyzing)
        // This scope ends before initializing the video generator. Qwen and
        // Wan model objects must not be kept resident simultaneously.
        let plans: [SegmentVisualPlan]
        do {
            let analyzer = try await QwenReferenceAnalyzer.load(modelDirectory: qwenModel, tokenizerDirectory: qwenTokenizer)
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
        let work = parent.appendingPathComponent(".generation-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let generator = try WanClipGenerator(verifiedResourceRoot: wanModels)
        var usedSeeds = Set<UInt32>()
        var completed: [URL] = []
        var hashes = Set<String>()
        for variant in 0..<3 {
            var clips: [URL] = []
            for plan in plans {
                try Task.checkCancellation()
                let name = "clip-\(variant)-\(plan.segment).mp4"
                let dest = work.appendingPathComponent(name)
                var seed: UInt32
                repeat { seed = UInt32.random(in: 0...UInt32.max) } while !usedSeeds.insert(seed).inserted
                let clip = try await generator.generate(prompt: plan.visualPrompts[variant],
                    seed: seed, output: dest) { phase in
                        progress(.generating(variant: variant + 1, segment: plan.segment + 1,
                                             segments: plans.count, phase: phase))
                    }
                clips.append(clip)
            }
            progress(.assembling(variant: variant + 1))
            let output = work.appendingPathComponent("Variant-\(variant + 1).mp4")
            try await GeneratedVideoAssembler.assemble(reference: reference.url, generatedClips: clips, output: output)
            // The file hash is a weak duplicate gate only; decoded frame and
            // semantic diversity validation remains a release-gating test.
            let generated = try await ImportedVideoReference.inspect(url: output)
            guard hashes.insert(generated.sha256).inserted else { throw VideoProjectError.duplicateOutput }
            completed.append(output)
            for clip in clips { try fm.removeItem(at: clip) }
        }
        let after = try await ImportedVideoReference.inspect(url: reference.url)
        guard after.sha256 == reference.sha256 else { throw VideoProjectError.referenceChanged }
        try Task.checkCancellation()
        try fm.moveItem(at: work, to: outputDirectory)
        return completed.map { outputDirectory.appendingPathComponent($0.lastPathComponent) }
    }
}
