import XCTest
@testable import MemesNative

final class StoryboardTests: XCTestCase {
    func testAcceptsThreeDistinctPrompts() throws {
        let text = #"{"variants":["A little clay robot trips over a sock","A paper penguin slides across a counter","A tiny owl stumbles onto a fluffy cushion"]}"#
        XCTAssertEqual(try StoryboardPrompts.validate(text).count, 3)
    }
    func testRejectsDuplicateAndMalformedModelResponses() {
        XCTAssertThrowsError(try StoryboardPrompts.validate(#"{"variants":["A robot dances very slowly","a robot dances very slowly!","A penguin jumps into a bucket"]}"#))
        XCTAssertThrowsError(try StoryboardPrompts.validate("Here is a story, not JSON."))
        XCTAssertThrowsError(try StoryboardPrompts.validate(#"{"variants":["A penguin trips over a sock"]}"#))
    }
}
