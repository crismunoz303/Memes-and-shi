import Foundation
import AVFoundation
import CoreGraphics

/// Low-cost decoded-pixel gate. Different MP4 byte hashes alone do not
/// prove different visuals. This detects near-identical sampled video content;
/// it deliberately does not claim semantic or aesthetic quality.
struct VideoVisualEvidence: Sendable {
    static let sampleFractions: [Double] = [0.08, 0.27, 0.5, 0.73, 0.92]
    static let width = 32, height = 18
    let samples: [[UInt8]]

    static func inspect(_ url: URL) async throws -> Self {
        let asset = AVURLAsset(url:url)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw StoryboardError.invalidReference }
        let generator = AVAssetImageGenerator(asset:asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width:128,height:128)
        generator.requestedTimeToleranceBefore = CMTime(value:1,timescale:24)
        generator.requestedTimeToleranceAfter = CMTime(value:1,timescale:24)
        defer { generator.cancelAllCGImageGeneration() }
        var samples: [[UInt8]] = []
        for fraction in sampleFractions {
            try Task.checkCancellation()
            let (image,_) = try await generator.image(at:CMTime(seconds:duration*fraction,preferredTimescale:600))
            var rgba = [UInt8](repeating:0,count:width*height*4)
            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard let space = CGColorSpace(name:CGColorSpace.sRGB),
                      let ctx = CGContext(data:bytes.baseAddress,width:width,height:height,bitsPerComponent:8,
                                           bytesPerRow:width*4,space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return false }
                ctx.interpolationQuality = .medium
                ctx.draw(image,in:CGRect(x:0,y:0,width:width,height:height))
                return true
            }
            guard ok else { throw VideoAssemblyError.message("Could not decode visual evidence") }
            var rgb = [UInt8](); rgb.reserveCapacity(width*height*3)
            for i in stride(from:0,to:rgba.count,by:4) { rgb.append(contentsOf:rgba[i..<i+3]) }
            samples.append(rgb)
        }
        return Self(samples:samples)
    }

    /// Reject only when ALL sample pairs differ by at most one 8-bit channel
    /// value on average. This conservative gate catches container/codec changes
    /// and nearly identical renders; different samples are not proof of good art.
    func matches(_ other: Self) -> Bool {
        guard samples.count == Self.sampleFractions.count, other.samples.count == samples.count else { return false }
        return zip(samples,other.samples).allSatisfy { a,b in
            guard a.count == Self.width*Self.height*3,b.count == a.count else { return false }
            let delta = zip(a,b).reduce(0) { $0 + abs(Int($1.0)-Int($1.1)) }
            return delta <= a.count
        }
    }
}
