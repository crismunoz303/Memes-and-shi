import Foundation

public enum ClipTimelineError: LocalizedError {
    case invalidDuration
    case invalidSegments
    public var errorDescription: String? {
        switch self {
        case .invalidDuration: return "The reference duration cannot be represented at the model frame rate."
        case .invalidSegments: return "Generated clips do not cover the reference timeline."
        }
    }
}

/// Model-native timeline. FastWan emits exactly 81 frames at 24 fps.
/// Cover the full source duration without reusing a generated scene.
public struct ClipTimeline: Equatable, Sendable {
    public static let framesPerClip = 81
    public static let fps = 24
    public struct Segment: Equatable, Sendable {
        public let index: Int
        public let startFrame: Int
        public let frameCount: Int
        public var startSeconds: Double { Double(startFrame) / Double(ClipTimeline.fps) }
        public var durationSeconds: Double { Double(frameCount) / Double(ClipTimeline.fps) }
    }
    public let sourceDuration: Double
    public let frameCount: Int
    public let segments: [Segment]

    public init(sourceDuration: Double) throws {
        let frames = (sourceDuration * Double(Self.fps)).rounded(.up)
        guard sourceDuration.isFinite, sourceDuration > 0, frames.isFinite,
              frames >= 1, frames < Double(Int.max - Self.framesPerClip)
        else { throw ClipTimelineError.invalidDuration }
        self.sourceDuration = sourceDuration
        self.frameCount = Int(frames)
        // Use a bounded schedule rather than an accidental enormous allocation.
        // This is a local memory guard, not a provider-enforced generation quota.
        let n = (frameCount + Self.framesPerClip - 1) / Self.framesPerClip
        guard n <= 100_000 else { throw ClipTimelineError.invalidDuration }
        self.segments = (0..<n).map { i in
            let start = i * Self.framesPerClip
            return Segment(index: i, startFrame: start, frameCount: min(Self.framesPerClip, Int(frames) - start))
        }
    }
}
