import XCTest
@testable import MemesNative

final class ClipTimelineTests: XCTestCase {
    func testOneNativeClip() throws {
        let t = try ClipTimeline(sourceDuration: 3.375)
        XCTAssertEqual(t.frameCount, 81)
        XCTAssertEqual(t.segments.map(\.frameCount), [81])
    }
    func testWholeReferenceNotNineSecondCap() throws {
        let t = try ClipTimeline(sourceDuration: 27.2)
        XCTAssertEqual(t.segments.count, 9)
        XCTAssertEqual(t.segments.map(\.frameCount).reduce(0, +), 653)
        XCTAssertEqual(t.segments.last?.frameCount, 5)
        for i in 1..<t.segments.count {
            XCTAssertEqual(t.segments[i].startFrame, t.segments[i-1].startFrame + t.segments[i-1].frameCount)
        }
        XCTAssertGreaterThanOrEqual(Double(t.frameCount) / 24, 27.2)
        XCTAssertLessThan(Double(t.frameCount) / 24 - 27.2, 1.0/24.0)
    }
    func testInvalidDuration() {
        XCTAssertThrowsError(try ClipTimeline(sourceDuration: 0))
        XCTAssertThrowsError(try ClipTimeline(sourceDuration: -.infinity))
        XCTAssertThrowsError(try ClipTimeline(sourceDuration: .nan))
    }
}
