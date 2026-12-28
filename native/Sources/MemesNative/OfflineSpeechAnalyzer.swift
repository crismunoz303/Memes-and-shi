import Foundation
import AVFoundation
import Speech

public struct SegmentTranscript: Sendable {
    public enum Status: String, Sendable { case silent, unavailable, noSpeech, partial, complete }
    public let status: Status
    public let textBySegment: [Int: String]
}

private struct SpeechWords: Sendable {
    struct Word: Sendable {
        var text: String
        var time: Double
        var duration: Double
    }
    var words: [Word] = []
    var completed = false
}

/// Callback bridge: completion/cancellation/timeout may race, but only the
/// first finish resumes the continuation. It never changes to network speech.
private final class SpeechBridge: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private var task: SFSpeechRecognitionTask?
    private var continuation: CheckedContinuation<SpeechWords, Never>?
    private var best = SpeechWords()

    func setContinuation(_ c: CheckedContinuation<SpeechWords, Never>) {
        lock.lock()
        if finished { let result = best; lock.unlock(); c.resume(returning: result); return }
        continuation = c
        lock.unlock()
    }
    func attach(_ task: SFSpeechRecognitionTask) {
        lock.lock()
        if finished { lock.unlock(); task.cancel(); return }
        self.task = task
        lock.unlock()
    }
    func update(_ transcription: SFTranscription, final: Bool) {
        lock.lock()
        if !finished {
            best.words = transcription.segments.map { .init(text: $0.substring, time: $0.timestamp, duration: $0.duration) }
            best.completed = final
        }
        lock.unlock()
    }
    func finish() {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        let c = continuation, t = task, value = best
        continuation = nil; task = nil
        lock.unlock()
        t?.cancel()
        c?.resume(returning: value)
    }
}

/// Optional, strictly local system speech recognition. The supplied movie is
/// the only source. No new voice, transcription API or soundtrack is generated.
public enum OfflineSpeechAnalyzer {
    public static func analyze(_ reference: ImportedVideoReference, locale: Locale = .current) async throws -> SegmentTranscript {
        guard reference.hasAudio else { return SegmentTranscript(status: .silent, textBySegment: [:]) }
        let auth: SFSpeechRecognizerAuthorizationStatus
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            auth = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        } else { auth = SFSpeechRecognizer.authorizationStatus() }
        guard auth == .authorized, let recognizer = SFSpeechRecognizer(locale: locale),
              recognizer.supportsOnDeviceRecognition, recognizer.isAvailable
        else { return SegmentTranscript(status: .unavailable, textBySegment: [:]) }

        let asset = AVURLAsset(url: reference.url)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var bySegment: [Int: [String]] = [:]
        var complete = true
        // Bounded chunks prevent a long upload from relying on a single
        // recognition request. Each word is mapped to its actual source time.
        let chunks = Int(ceil(reference.timeline.sourceDuration / 45))
        for index in 0..<chunks {
            try Task.checkCancellation()
            let offset = Double(index) * 45
            let duration = min(45, reference.timeline.sourceDuration - offset)
            let output = dir.appendingPathComponent("speech-\(index).m4a")
            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A),
                  exporter.supportedFileTypes.contains(.m4a)
            else { return SegmentTranscript(status: .unavailable, textBySegment: [:]) }
            exporter.timeRange = CMTimeRange(start: CMTime(seconds: offset, preferredTimescale: 600),
                                               duration: CMTime(seconds: duration, preferredTimescale: 600))
            do { try await exporter.export(to: output, as: .m4a) }
            catch {
                try Task.checkCancellation()
                complete = false
                continue
            }
            let result = await recognize(recognizer, output)
            try Task.checkCancellation()
            complete = complete && result.completed
            for word in result.words {
                let midpoint = offset + word.time + word.duration / 2
                guard midpoint.isFinite, midpoint >= 0, midpoint < reference.timeline.sourceDuration else { continue }
                let segment = Int(midpoint / (Double(ClipTimeline.framesPerClip) / Double(ClipTimeline.fps)))
                bySegment[segment, default: []].append(word.text)
            }
            try? FileManager.default.removeItem(at: output)
        }
        let result = bySegment.mapValues { $0.joined(separator: " ") }
        let status: SegmentTranscript.Status = complete ? (result.isEmpty ? .noSpeech : .complete) : .partial
        return SegmentTranscript(status: status, textBySegment: result)
    }

    private static func recognize(_ recognizer: SFSpeechRecognizer, _ url: URL) async -> SpeechWords {
        let bridge = SpeechBridge()
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { c in
                bridge.setContinuation(c)
                let request = SFSpeechURLRecognitionRequest(url: url)
                request.requiresOnDeviceRecognition = true
                request.shouldReportPartialResults = true
                let task = recognizer.recognitionTask(with: request) { result, error in
                    if let result { bridge.update(result.bestTranscription, final: result.isFinal) }
                    if error != nil || result?.isFinal == true { bridge.finish() }
                }
                bridge.attach(task)
                DispatchQueue.global().asyncAfter(deadline: .now() + 65) { bridge.finish() }
            }
        }, onCancel: { bridge.finish() })
    }
}
