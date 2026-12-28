import XCTest
@testable import MemesNative

final class RenderCheckpointTests: XCTestCase {
    func testRoundTripAndDifferentReferenceRejection() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let plans = [SegmentVisualPlan(segment: 0, actualSampleSeconds: 1.0, description: "A ball rolls.",
                                       visualPrompts: ["First scene", "Second scene", "Third scene"])]
        var checkpoint = RenderCheckpoint.fresh(reference: "reference-1", models: "model-1", plans: plans)
        checkpoint.clips["clip-0-0.mp4"] = "testdigest"
        try checkpoint.save(directory: folder)
        let reloaded = try XCTUnwrap(RenderCheckpoint.load(directory: folder))
        XCTAssertEqual(reloaded, checkpoint)
        XCTAssertEqual(Set(reloaded.seeds.flatMap { $0 }).count, 3)
        XCTAssertNoThrow(try reloaded.validate(reference: "reference-1", models: "model-1", plans: plans))
        XCTAssertThrowsError(try reloaded.validate(reference: "reference-2", models: "model-1", plans: plans))
        XCTAssertThrowsError(try reloaded.validate(reference: "reference-1", models: "model-2", plans: plans))
    }
}
