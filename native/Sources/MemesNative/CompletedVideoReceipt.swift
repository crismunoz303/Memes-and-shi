import Foundation

struct CompletedVideoReceipt: Codable, Sendable {
    let schema: Int
    let sourceSHA256: String
    let outputs: [String: String]
    static let filename = ".completion-receipt.json"

    static func make(reference: ImportedVideoReference, checkpoint: RenderCheckpoint) throws -> Self {
        let outputs = Dictionary(uniqueKeysWithValues: (0..<3).compactMap { n in
            checkpoint.variants[String(n)].map { ("Variant-\(n+1).mp4", $0) }
        })
        guard outputs.count == 3, Set(outputs.values).count == 3 else { throw VideoProjectError.duplicateOutput }
        return Self(schema: 1, sourceSHA256: reference.sha256, outputs: outputs)
    }

    func write(to root: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(self).write(to: root.appendingPathComponent(Self.filename), options: [.atomic])
    }

    static func verify(reference: ImportedVideoReference, directory: URL) async throws -> [URL] {
        let receipt = try JSONDecoder().decode(Self.self,
            from: Data(contentsOf: directory.appendingPathComponent(filename)))
        let names = (1...3).map { "Variant-\($0).mp4" }
        guard receipt.schema == 1, receipt.sourceSHA256 == reference.sha256,
              Set(receipt.outputs.keys) == Set(names), Set(receipt.outputs.values).count == 3 else {
            throw VideoProjectError.checkpointMismatch
        }
        let current = try await ImportedVideoReference.inspect(url: reference.url)
        guard current.sha256 == reference.sha256 else { throw VideoProjectError.referenceChanged }
        var urls: [URL] = []
        var visualEvidence = [try await VideoVisualEvidence.inspect(reference.url)]
        for name in names {
            let url = directory.appendingPathComponent(name)
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { throw VideoProjectError.checkpointMismatch }
            let actual = try await ImportedVideoReference.inspect(url: url)
            guard actual.sha256 == receipt.outputs[name],
                  actual.hasAudio == reference.hasAudio,
                  abs(actual.timeline.sourceDuration-reference.timeline.sourceDuration) <= 1.0/Double(ClipTimeline.fps)+0.001 else {
                throw VideoProjectError.checkpointMismatch
            }
            let visual = try await VideoVisualEvidence.inspect(url)
            guard !visualEvidence.contains(where:{ $0.matches(visual) }) else { throw VideoProjectError.duplicateVisualOutput }
            visualEvidence.append(visual)
            urls.append(url)
        }
        return urls
    }
}
