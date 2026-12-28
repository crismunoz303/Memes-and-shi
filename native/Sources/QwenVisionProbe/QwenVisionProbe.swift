import Foundation
import CoreGraphics
import MemesNative

@main
struct QwenVisionProbe {
    static func main() async throws {
        guard CommandLine.arguments.count == 3 else {
            throw QwenAnalysisError.unavailable("Usage: QwenVisionProbe <model directory> <tokenizer directory>")
        }
        let analyzer = try await QwenReferenceAnalyzer.load(
            modelDirectory: URL(fileURLWithPath: CommandLine.arguments[1]),
            tokenizerDirectory: URL(fileURLWithPath: CommandLine.arguments[2]))
        // Synthetic non-copyrighted, distinct test images. Same question for
        // both so the expected response is determined by actual image input.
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
            let response = try await analyzer.analyze(image,
                question: "What is the dominant color in this image? Answer using one English color word.",
                maxTokens: 24)
            print("Actual model response for \(label): \(response)")
            let words = response.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
            let opposite = label == "red" ? "blue" : "red"
            guard words.contains(label), !words.contains(opposite) else {
                throw QwenAnalysisError.unavailable("Vision probe failed for \(label); response was \(response).")
            }
        }
        print("PASS: actual Qwen3-VL distinguished two independent synthetic images.")
    }
}
