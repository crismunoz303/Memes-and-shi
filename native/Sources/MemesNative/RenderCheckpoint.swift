import Foundation

/// Private, per-project checkpoint. Receipts bind each generated clip to the
/// exact imported reference, selected models, storyboard and unique seed.
struct RenderCheckpoint: Codable, Equatable, Sendable {
    static let currentVersion = 1
    let version: Int
    let sourceSHA256: String
    let modelFingerprint: String
    let plans: [SegmentVisualPlan]
    var seeds: [[UInt32]]
    var clips: [String: String] = [:]
    var variants: [String: String] = [:]

    static func fresh(reference: String, models: String, plans: [SegmentVisualPlan]) -> Self {
        var used = Set<UInt32>()
        let seeds = (0..<3).map { _ in
            plans.map { _ -> UInt32 in
                var seed: UInt32
                repeat { seed = UInt32.random(in: 0...UInt32.max) } while !used.insert(seed).inserted
                return seed
            }
        }
        return Self(version: Self.currentVersion, sourceSHA256: reference, modelFingerprint: models, plans: plans, seeds: seeds)
    }

    mutating func resetVariant(_ variant: Int) {
        var used = Set(seeds.flatMap { $0 })
        seeds[variant] = plans.map { _ -> UInt32 in
            var seed: UInt32
            repeat { seed = UInt32.random(in:0...UInt32.max) } while !used.insert(seed).inserted
            return seed
        }
        variants.removeValue(forKey:String(variant))
        for plan in plans { clips.removeValue(forKey:"clip-\(variant)-\(plan.segment).mp4") }
    }

    static func directory(for destination: URL) -> URL {
        destination.deletingLastPathComponent().appendingPathComponent(".\(destination.lastPathComponent).inprogress", isDirectory: true)
    }

    static func load(directory: URL) throws -> Self? {
        let file = directory.appendingPathComponent("checkpoint.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
    }

    func save(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        #if os(iOS)
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
        let options: Data.WritingOptions = [.atomic]
        #endif
        try encoder.encode(self).write(to: directory.appendingPathComponent("checkpoint.json"), options: options)
    }

    func validate(reference: String, models: String, plans: [SegmentVisualPlan]) throws {
        guard version == Self.currentVersion, sourceSHA256 == reference, modelFingerprint == models,
              self.plans == plans, seeds.count == 3,
              seeds.allSatisfy({ $0.count == plans.count }),
              Set(seeds.flatMap { $0 }).count == 3 * plans.count
        else { throw VideoProjectError.checkpointMismatch }
    }
}
