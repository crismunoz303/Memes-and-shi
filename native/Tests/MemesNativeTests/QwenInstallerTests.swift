import Foundation
import CryptoKit
import XCTest
@testable import MemesNative

final class QwenInstallerTests: XCTestCase {
    func testAtomicInstallAndResume() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bytes = Data("fixture model byte test".utf8)
        let sha = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let entry = QwenAssetVerifier.Entry(folder: "qwen", path: "test.bin", size: UInt64(bytes.count), sha256: sha)
        var requests = 0
        try await QwenAssetInstaller.installEntry(root: root, entry: entry) { url in
            requests += 1
            XCTAssertEqual(url.scheme, "https")
            XCTAssertTrue(url.absoluteString.contains("d6b9724596491d268b1688ef606263be2471563f"))
            let temp = root.appendingPathComponent("temp.bin")
            try bytes.write(to: temp)
            return (temp, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("qwen/test.bin")), bytes)
        try await QwenAssetInstaller.installEntry(root: root, entry: entry) { _ in
            requests += 1
            throw CocoaError(.fileReadUnknown)
        }
        XCTAssertEqual(requests, 1)
    }

    func testCorruptedDownloadNotInstalled() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let entry = QwenAssetVerifier.Entry(folder: "qwen", path: "test.bin", size: 1, sha256: String(repeating: "0", count: 64))
        do {
            try await QwenAssetInstaller.installEntry(root: root, entry: entry) { url in
                let temp = root.appendingPathComponent("temp.bin")
                try Data([1]).write(to: temp)
                return (temp, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            XCTFail("Corrupted bytes were accepted")
        } catch { XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("qwen/test.bin").path)) }
    }
}
