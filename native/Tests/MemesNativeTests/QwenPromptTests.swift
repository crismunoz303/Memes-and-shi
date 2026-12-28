import XCTest
@testable import MemesNative

final class QwenPromptTests: XCTestCase {
    func testImagePromptHasExactly196VisionTokens() {
        let ids = QwenReferenceAnalyzer.imagePromptIDs(question: "A", imageTokenCount: 196) { _ in [42] }
        XCTAssertEqual(ids.filter { $0 == 151655 }.count, 196)
        XCTAssertEqual(ids.first, 151644)
        XCTAssertEqual(ids.filter { $0 == 151652 }.count, 1)
        XCTAssertEqual(ids.filter { $0 == 151653 }.count, 1)
        XCTAssertEqual(ids.filter { $0 == 151645 }.count, 1)
    }
    func testQuestionUsesCurrentInput() {
        let encode: (String) -> [Int32] = { text in text == "first" ? [17] : text == "second" ? [23] : [42] }
        let first = QwenReferenceAnalyzer.imagePromptIDs(question: "first", imageTokenCount: 196, encode: encode)
        let second = QwenReferenceAnalyzer.imagePromptIDs(question: "second", imageTokenCount: 196, encode: encode)
        XCTAssertTrue(first.contains(17))
        XCTAssertFalse(second.contains(17))
        XCTAssertTrue(second.contains(23))
        XCTAssertNotEqual(first, second)
    }
}
