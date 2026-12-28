import Foundation
import CoreGraphics
import CoreML

public struct QwenHealthReport: Sendable {
    public let devices: [String]
    public let textResponse: String
    public let redResponse: String
    public let blueResponse: String
    public let passed: Bool
}

/// Real local inference, not a synthetic result. Used on the actual iPhone
/// before rendering expensive diffusion clips. The two CGImages are basic
/// test color fields, not a source video or substitute for generated output.
public enum QwenHealthCheck {
    /// Non-actor-isolated asynchronous entry point for the phone UI.
    public static func run(modelDirectory: URL, tokenizerDirectory: URL) async throws -> QwenHealthReport {
        try QwenAssetVerifier.verify(modelDirectory: modelDirectory, tokenizerDirectory: tokenizerDirectory)
        let analyzer = try await QwenReferenceAnalyzer.load(modelDirectory: modelDirectory, tokenizerDirectory: tokenizerDirectory)
        return try await run(analyzer: analyzer)
    }

    public static func run(analyzer: QwenReferenceAnalyzer) async throws -> QwenHealthReport {
        let devices = MLModel.availableComputeDevices.map { String(describing: $0) }
        let text = try await analyzer.answerText("What is two plus two? Answer with a single digit.", maxTokens: 16)
        let red = try await colorResponse(analyzer, color: CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        let blue = try await colorResponse(analyzer, color: CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        let textPass = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)) == "4"
        let passed = textPass && colorPass(red, expected: "red", other: "blue") &&
            colorPass(blue, expected: "blue", other: "red")
        return QwenHealthReport(devices: devices, textResponse: text, redResponse: red,
                                blueResponse: blue, passed: passed)
    }

    static func colorPass(_ answer: String, expected: String, other: String) -> Bool {
        let words = answer.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
        return words.contains(expected) && !words.contains(other)
    }

    private static func colorResponse(_ analyzer: QwenReferenceAnalyzer, color: CGColor) async throws -> String {
        try Task.checkCancellation()
        guard let ctx = CGContext(data: nil, width: 448, height: 448, bitsPerComponent: 8,
            bytesPerRow: 448*4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw QwenAnalysisError.unavailable("Could not allocate model diagnostic image.")
        }
        ctx.setFillColor(color)
        ctx.fill(CGRect(x: 0, y: 0, width: 448, height: 448))
        guard let image = ctx.makeImage() else { throw QwenAnalysisError.unavailable("Could not create model diagnostic image.") }
        return try await analyzer.analyze(image, question: "What is the dominant color in this image? Answer using one English color word.", maxTokens: 24)
    }
}
