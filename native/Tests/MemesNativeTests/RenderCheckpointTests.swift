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
    func testRetryChangesOnlyInvalidVariantSeeds() {
        let plans=[SegmentVisualPlan(segment:0,actualSampleSeconds:1,description:"sample",visualPrompts:["one","two","three"])]
        var checkpoint=RenderCheckpoint.fresh(reference:"a",models:"b",plans:plans)
        let prior=checkpoint.seeds
        checkpoint.clips["clip-0-0.mp4"]="keep"
        checkpoint.clips["clip-1-0.mp4"]="remove"
        checkpoint.variants["1"]="remove"
        checkpoint.resetVariant(1)
        XCTAssertEqual(checkpoint.seeds[0],prior[0]); XCTAssertEqual(checkpoint.seeds[2],prior[2])
        XCTAssertFalse(Set(prior.flatMap{$0}).contains(checkpoint.seeds[1][0]))
        XCTAssertEqual(checkpoint.clips["clip-0-0.mp4"],"keep")
        XCTAssertNil(checkpoint.clips["clip-1-0.mp4"]); XCTAssertNil(checkpoint.variants["1"])
    }

}
