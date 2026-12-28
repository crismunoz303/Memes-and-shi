import AVFoundation
import AudioToolbox
import CoreMedia
import CoreGraphics
import Foundation
import XCTest
@testable import MemesNative

final class VideoAssemblyTests: XCTestCase {
    private func writeVideo(_ url: URL, frameCount: Int, color: (UInt8, UInt8, UInt8)) throws {
        let width = 64, height = 64
        var data = [UInt8](repeating: 0, count: frameCount * width * height * 3)
        for i in stride(from: 0, to: data.count, by: 3) {
            data[i] = color.0; data[i+1] = color.1; data[i+2] = color.2
        }
        try MP4VideoWriter.write(rgbFrames: data, frameCount: frameCount, width: width, height: height,
                                 fps: 24, bitRate: 600_000, to: url)
    }

    /// A non-musical test signal: silence alternating with a simple tone.
    /// The app's export must use the reference track rather than audio from clips.
    private func writeTone(_ url: URL, duration: Double) throws {
        let sampleRate = 48_000.0
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let count = AVAudioFrameCount(duration * sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        let samples = buffer.floatChannelData![0]
        for i in 0..<Int(count) {
            let t = Double(i) / sampleRate
            samples[i] = (t > 0.5 && t < 1.5 || t > 3.4 && t < 4.0) ? Float(0.2 * sin(2.0 * .pi * 700 * t)) : 0
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }

    private func sourceWithTone(video: URL, tone: URL, output: URL) async throws {
        let comp = AVMutableComposition()
        let videoAsset = AVURLAsset(url: video), toneAsset = AVURLAsset(url: tone)
        let srcVideo = try await videoAsset.loadTracks(withMediaType: .video).first!
        let srcAudio = try await toneAsset.loadTracks(withMediaType: .audio).first!
        let v = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
        let a = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
        let videoRange = try await srcVideo.load(.timeRange)
        let audioRange = try await srcAudio.load(.timeRange)
        try v.insertTimeRange(videoRange, of: srcVideo, at: .zero)
        try a.insertTimeRange(audioRange, of: srcAudio, at: .zero)
        let exporter = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality)!
        try await exporter.export(to: output, as: .mp4)
    }

    private func pixel(_ asset: AVURLAsset, seconds: Double) async throws -> [UInt8] {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let (image, _) = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600))
        var bytes = [UInt8](repeating: 0, count: 4)
        let succeeded = bytes.withUnsafeMutableBytes { memory -> Bool in
            guard let context = CGContext(data: memory.baseAddress, width: 1, height: 1,
                                          bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        XCTAssertTrue(succeeded)
        return Array(bytes.prefix(3))
    }

    /// Compare actual PCM decoded from reference and output. Use coarse
    /// 0.25-second energy windows, insensitive to necessary AAC codec conversion.
    private func audioEnergy(_ asset: AVURLAsset) async throws -> [Double] {
        let track = try await asset.loadTracks(withMediaType: .audio).first!
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ])
        guard reader.canAdd(out) else { throw VideoAssemblyError.message("Cannot decode audio") }
        reader.add(out)
        guard reader.startReading() else { throw VideoAssemblyError.message("Cannot start audio decode") }
        var full = [Int16]()
        while let sample = out.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Int16](repeating: 0, count: length / 2)
            let status = chunk.withUnsafeMutableBytes { memory in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: memory.baseAddress!)
            }
            guard status == kCMBlockBufferNoErr else { throw VideoAssemblyError.message("Cannot read PCM bytes") }
            full.append(contentsOf: chunk)
        }
        XCTAssertEqual(reader.status, .completed)
        let window = 12_000
        return stride(from: 0, to: full.count - window + 1, by: window).map { start in
            full[start..<start+window].reduce(0.0) { acc, value in
                let v = Double(value) / 32768
                return acc + v*v
            } / Double(window)
        }
    }

    func testRealMP4StitchAndCurrentAudio() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("source-red.mp4")
        let audio = dir.appendingPathComponent("fixture.caf")
        let reference = dir.appendingPathComponent("reference.mp4")
        let clip1 = dir.appendingPathComponent("blue.mp4")
        let clip2 = dir.appendingPathComponent("green.mp4")
        let output = dir.appendingPathComponent("output.mp4")
        // 101 frames = 4.208 seconds: must require two independently generated clips.
        try writeVideo(source, frameCount: 101, color: (210, 0, 0))
        try writeTone(audio, duration: 4.2)
        try await sourceWithTone(video: source, tone: audio, output: reference)
        try writeVideo(clip1, frameCount: 81, color: (0, 0, 210))
        try writeVideo(clip2, frameCount: 81, color: (0, 210, 0))
        try await GeneratedVideoAssembler.assemble(reference: reference, generatedClips: [clip1, clip2], output: output)
        let a = AVURLAsset(url: reference), b = AVURLAsset(url: output)
        let sourceDuration = try await a.load(.duration).seconds
        let outputDuration = try await b.load(.duration).seconds
        XCTAssertEqual(sourceDuration, outputDuration, accuracy: 1.0 / 24 + 0.002)
        let first = try await pixel(b, seconds: 1.0), last = try await pixel(b, seconds: 3.75)
        XCTAssertGreaterThan(Int(first[2]), 120)
        XCTAssertLessThan(Int(first[0]), 50)
        XCTAssertGreaterThan(Int(last[1]), 120)
        XCTAssertLessThan(Int(last[0]), 50)
        let before = try await audioEnergy(a), after = try await audioEnergy(b)
        guard min(before.count, after.count) >= 16 else { return XCTFail("Decoded audio is too short") }
        // Compare 16 full windows including both timed signal bursts. This
        // rejects silent or substituted source tracks and substantial drift.
        for i in 0..<16 { XCTAssertEqual(before[i], after[i], accuracy: 0.004) }
        XCTAssertGreaterThan(after[3], 0.01)
        XCTAssertLessThan(after[8], 0.001)
        XCTAssertGreaterThan(after[15], 0.01)
    }

    func testDecodedPixelEvidenceRejectsSameVisualEvenWithSeparateExports() async throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let red=dir.appendingPathComponent("one.mp4"), duplicate=dir.appendingPathComponent("two.mp4"), blue=dir.appendingPathComponent("three.mp4")
        try writeVideo(red,frameCount:48,color:(200,0,0))
        try writeVideo(duplicate,frameCount:48,color:(200,0,0))
        try writeVideo(blue,frameCount:48,color:(0,0,200))
        let a=try await VideoVisualEvidence.inspect(red),b=try await VideoVisualEvidence.inspect(duplicate),c=try await VideoVisualEvidence.inspect(blue)
        XCTAssertTrue(a.matches(b)); XCTAssertFalse(a.matches(c))
    }

    func testCompletedReceiptRecoversAndRejectsChangedExport() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("reference.mp4")
        try writeVideo(source, frameCount: 48, color: (50, 50, 50))
        let reference = try await ImportedVideoReference.inspect(url: source)
        var checkpoint = RenderCheckpoint.fresh(reference: reference.sha256, models: "fixture", plans: [])
        let output = root.appendingPathComponent("finished", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let colors: [(UInt8,UInt8,UInt8)] = [(200,0,0),(0,200,0),(0,0,200)]
        for i in 0..<3 {
            let target = output.appendingPathComponent("Variant-\(i+1).mp4")
            try writeVideo(target, frameCount: 48, color: colors[i])
            checkpoint.variants[String(i)] = try await ImportedVideoReference.inspect(url: target).sha256
        }
        try CompletedVideoReceipt.make(reference: reference, checkpoint: checkpoint).write(to: output)
        let recovered = try await VideoProjectGenerator.recoverCompleted(reference: reference, outputDirectory: output)
        XCTAssertEqual(recovered.map(\.lastPathComponent), ["Variant-1.mp4","Variant-2.mp4","Variant-3.mp4"])
        try FileManager.default.removeItem(at: recovered[1])
        try writeVideo(recovered[1], frameCount: 48, color: (150,150,0))
        do {
            _ = try await VideoProjectGenerator.recoverCompleted(reference: reference, outputDirectory: output)
            XCTFail("Changed export was accepted")
        } catch VideoProjectError.checkpointMismatch { }
    }
}
