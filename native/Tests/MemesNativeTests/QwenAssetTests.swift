import XCTest
import Foundation
import CryptoKit
@testable import MemesNative

final class QwenAssetTests: XCTestCase {
    func testPinnedInventoryAndIntegrity() throws {
        XCTAssertEqual(QwenAssetVerifier.entries.count, 28)
        XCTAssertEqual(QwenAssetVerifier.entries.reduce(UInt64(0)) { $0 + $1.size }, 3_115_916_244)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bytes = Data("pinned".utf8)
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let entries = [QwenAssetVerifier.Entry(folder: "qwen", path: "weight.bin", size: UInt64(bytes.count), sha256: hash)]
        let weight = root.appendingPathComponent("weight.bin")
        XCTAssertThrowsError(try QwenAssetVerifier.verifyDirectory(root, entries: entries))
        try bytes.write(to: weight)
        XCTAssertNoThrow(try QwenAssetVerifier.verifyDirectory(root, entries: entries))
        let shadow = root.appendingPathComponent("chunk_0.mlmodelc", isDirectory: true)
        try FileManager.default.createDirectory(at: shadow, withIntermediateDirectories: true)
        try bytes.write(to: shadow.appendingPathComponent("unverified.bin"))
        XCTAssertThrowsError(try QwenAssetVerifier.verifyDirectory(root, entries: entries))
        try FileManager.default.removeItem(at: shadow)
        try Data("change".utf8).write(to: weight)
        XCTAssertThrowsError(try QwenAssetVerifier.verifyDirectory(root, entries: entries))
    }
    func testColorQualityGate() {
        XCTAssertTrue(QwenHealthCheck.colorPass("Red.", expected: "red", other: "blue"))
        XCTAssertFalse(QwenHealthCheck.colorPass("Red blue", expected: "red", other: "blue"))
        XCTAssertFalse(QwenHealthCheck.colorPass("-filter-chart几张宇multipart", expected: "red", other: "blue"))
    }
}
