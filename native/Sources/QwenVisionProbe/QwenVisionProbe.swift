import Foundation
import CoreGraphics
import CoreML
import MemesNative

@main
struct QwenVisionProbe {
    static func main() async {
        do {
            try await run()
        } catch {
            FileHandle.standardError.write(Data(("FAIL: " + error.localizedDescription + "\n").utf8))
            exit(EXIT_FAILURE)
        }
    }

    static func run() async throws {
        guard CommandLine.arguments.count == 3 else {
            throw QwenAnalysisError.unavailable("Usage: QwenVisionProbe <model directory> <tokenizer directory>")
        }
        // A virtual Apple Silicon runner may expose only the CPU/GPU rather
        // than an actual Neural Engine. Report what Core ML sees, never infer
        // device equivalence just because the host architecture is arm64.
        print("Core ML available devices: \(MLModel.availableComputeDevices)")
        let analyzer = try await QwenReferenceAnalyzer.load(
            modelDirectory: URL(fileURLWithPath: CommandLine.arguments[1]),
            tokenizerDirectory: URL(fileURLWithPath: CommandLine.arguments[2]))
        var failures: [String] = []
        do {
            let response = try await analyzer.answerText("What is two plus two? Answer with a single digit.", maxTokens: 16)
            print("Actual text control response: \(response)")
            if !response.split(whereSeparator: { !$0.isNumber }).contains("4") {
                failures.append("text control")
            }
        } catch {
            print("Text control error: \(error.localizedDescription)")
            failures.append("text control error")
        }
        // Same question across synthetic non-copyrighted independent images.
        for (label, color) in [
            ("red", CGColor(red: 1, green: 0, blue: 0, alpha: 1)),
            ("blue", CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        ] {
            guard let context = CGContext(data: nil, width: 448, height: 448,
                bitsPerComponent: 8, bytesPerRow: 448 * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw QwenAnalysisError.unavailable("Could not allocate synthetic image.") }
            context.setFillColor(color)
            context.fill(CGRect(x: 0, y: 0, width: 448, height: 448))
            guard let image = context.makeImage()
            else { throw QwenAnalysisError.unavailable("Could not create image.") }
            do {
                let response = try await analyzer.analyze(image,
                    question: "What is the dominant color in this image? Answer using one English color word.",
                    maxTokens: 24)
                print("Actual model response for \(label): \(response)")
                let words = response.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
                let opposite = label == "red" ? "blue" : "red"
                if !words.contains(label) || words.contains(opposite) {
                    failures.append("vision \(label)")
                }
            } catch {
                print("Vision \(label) error: \(error.localizedDescription)")
                failures.append("vision \(label) error")
            }
        }
        guard failures.isEmpty else {
            throw QwenAnalysisError.unavailable("Inference quality gate did not pass: \(failures.joined(separator: ", ")).")
        }
        print("PASS: actual Qwen3-VL distinguished two independent synthetic images.")
    }
}
