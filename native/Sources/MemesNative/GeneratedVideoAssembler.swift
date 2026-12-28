import AVFoundation
import Foundation

public enum VideoAssemblyError: LocalizedError {
    case message(String)
    public var errorDescription: String? {
        switch self { case .message(let s): return s }
    }
}

/// Joins genuine generated clips; the reference is read only for duration
/// and its audio tracks. The current reference's video track is never inserted.
public enum GeneratedVideoAssembler {
    public static func assemble(reference: URL, generatedClips: [URL],
                                output: URL) async throws {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: output.path),
              Set(generatedClips.map(\.standardizedFileURL)).count == generatedClips.count,
              !generatedClips.map(\.standardizedFileURL).contains(reference.standardizedFileURL)
        else { throw VideoAssemblyError.message("Use distinct generated clips and a new output path.") }
        let referenceAsset = AVURLAsset(url: reference)
        let sourceDuration = try await referenceAsset.load(.duration)
        let plan = try ClipTimeline(sourceDuration: sourceDuration.seconds)
        guard generatedClips.count == plan.segments.count else {
            throw ClipTimelineError.invalidSegments
        }
        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video,
                                                        preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw VideoAssemblyError.message("Cannot create output video track.") }
        var cursor = CMTime.zero
        var expectedSize: CGSize?
        var expectedTransform: CGAffineTransform?
        for (segment, url) in zip(plan.segments, generatedClips) {
            try Task.checkCancellation()
            let asset = AVURLAsset(url: url)
            guard let source = try await asset.loadTracks(withMediaType: .video).first
            else { throw VideoAssemblyError.message("A generated clip has no video track.") }
            let range = try await source.load(.timeRange)
            let size = try await source.load(.naturalSize)
            let transform = try await source.load(.preferredTransform)
            if let expectedSize, let expectedTransform {
                guard size == expectedSize, transform == expectedTransform
                else { throw VideoAssemblyError.message("Generated clip dimensions or orientation differ.") }
            } else {
                expectedSize = size; expectedTransform = transform
                video.preferredTransform = transform
            }
            let remaining = CMTimeSubtract(sourceDuration, cursor)
            guard remaining > .zero else { throw ClipTimelineError.invalidSegments }
            let planned = CMTime(value: Int64(segment.frameCount), timescale: Int32(ClipTimeline.fps))
            let duration = CMTimeMinimum(remaining, planned)
            guard range.duration >= duration else {
                throw VideoAssemblyError.message("Generated clip \(segment.index + 1) is shorter than its required timeline segment.")
            }
            try video.insertTimeRange(CMTimeRange(start: range.start, duration: duration), of: source, at: cursor)
            cursor = CMTimeAdd(cursor, duration)
        }
        guard cursor == sourceDuration else { throw ClipTimelineError.invalidSegments }
        let sourceRange = CMTimeRange(start: .zero, duration: sourceDuration)
        let originalAudio = try await referenceAsset.loadTracks(withMediaType: .audio)
        for source in originalAudio {
            let overlap = CMTimeRangeGetIntersection(try await source.load(.timeRange), otherRange: sourceRange)
            guard overlap.isValid, overlap.duration > .zero else { continue }
            guard let audio = composition.addMutableTrack(withMediaType: .audio,
                                                           preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw VideoAssemblyError.message("Cannot create original-audio track.") }
            try audio.insertTimeRange(overlap, of: source, at: overlap.start)
        }
        try Task.checkCancellation()
        let temp = output.deletingLastPathComponent().appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        defer { try? fm.removeItem(at: temp) }
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality),
              exporter.supportedFileTypes.contains(.mp4)
        else { throw VideoAssemblyError.message("MP4 export is unavailable.") }
        exporter.timeRange = sourceRange
        try await exporter.export(to: temp, as: .mp4)
        try Task.checkCancellation()
        let result = AVURLAsset(url: temp)
        let duration = try await result.load(.duration).seconds
        let resultVideo = try await result.loadTracks(withMediaType: .video)
        let resultAudio = try await result.loadTracks(withMediaType: .audio)
        guard duration.isFinite, abs(duration - sourceDuration.seconds) <= 1.0 / Double(ClipTimeline.fps) + 0.001,
              !resultVideo.isEmpty, originalAudio.isEmpty || !resultAudio.isEmpty
        else { throw VideoAssemblyError.message("Export did not preserve the required duration or track layout.") }
        try fm.moveItem(at: temp, to: output)
    }
}
