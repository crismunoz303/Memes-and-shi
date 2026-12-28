import Foundation
import XCTest
@testable import MemesNative

final class WanClipGeneratorTests: XCTestCase {
    func testMissingAssetsFailBeforeModelInference() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertThrowsError(try WanClipGenerator(verifiedResourceRoot: directory)) { error in
            guard let e = error as? WanClipGenerationError, case .missingAssets(let names) = e else {
                return XCTFail("unexpected error: \(error)")
            }
            XCTAssertTrue(names.contains("Block00.mlmodelc"))
            XCTAssertTrue(names.contains("T5Final.mlmodelc"))
            XCTAssertTrue(names.contains("tokenizer.json"))
            XCTAssertTrue(names.contains("TaeDecoder.mlmodelc"))
        }
    }

    func testModelNativeClipMatchesTimeline() {
        XCTAssertEqual(Wan22Pipeline.frameCount, ClipTimeline.framesPerClip)
        XCTAssertEqual(Int(Wan22Pipeline.fps), ClipTimeline.fps)
        XCTAssertEqual(Wan22Pipeline.width, 832)
        XCTAssertEqual(Wan22Pipeline.height, 480)
    }
}
