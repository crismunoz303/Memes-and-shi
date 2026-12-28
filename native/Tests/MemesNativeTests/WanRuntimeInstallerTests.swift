import Foundation
import XCTest
@testable import MemesNative

final class WanRuntimeInstallerTests: XCTestCase {
    private let path = "Block00.mlmodelc/weights/weight.bin"
    private let bytes = Data("known test weight bytes".utf8)
    private let archive = Data(base64Encoded: "UEsDBC0AAAAIAAAAIVATuRol//////////8jABQAQmxvY2swMC5tbG1vZGVsYy93ZWlnaHRzL3dlaWdodC5iaW4BABAAFwAAAAAAAAAXAAAAAAAAAMvOyy/PUyhJLS5RKE/NTM8oUUiqBPIAUEsBAi0DLQAAAAgAAAAhUBO5GiUXAAAAFwAAACMAAAAAAAAAAAAAAKSBAAAAAEJsb2NrMDAubWxtb2RlbGMvd2VpZ2h0cy93ZWlnaHQuYmluUEsFBgAAAAABAAEAUQAAAGwAAAAAAA==")!
    private let unlistedArchive = Data(base64Encoded: "UEsDBC0AAAAIAAAAIVATuRol//////////8jABQAQmxvY2swMC5tbG1vZGVsYy93ZWlnaHRzL3dlaWdodC5iaW4BABAAFwAAAAAAAAAXAAAAAAAAAMvOyy/PUyhJLS5RKE/NTM8oUUiqBPIAUEsDBC0AAAAIAAAAIVC/Emtz//////////8JABQALi4vZXNjYXBlAQAQAAsAAAAAAAAADQAAAAAAAADLyy9RSMzJyS9PTQEAUEsBAi0DLQAAAAgAAAAhUBO5GiUXAAAAFwAAACMAAAAAAAAAAAAAAKSBAAAAAEJsb2NrMDAubWxtb2RlbGMvd2VpZ2h0cy93ZWlnaHQuYmluUEsBAi0DLQAAAAgAAAAhUL8Sa3MNAAAACwAAAAkAAAAAAAAAAAAAAKSBbAAAAC4uL2VzY2FwZVBLBQYAAAAAAgACAIgAAAC0AAAAAAA=")!

    private func fixture(_ data: Data, wrongHash: Bool = false, body: (URL, URL, WanRuntimeInstaller.Shard) throws -> Void) throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = temp.appendingPathComponent("runtime",isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:temp) }
        let file = temp.appendingPathComponent("wan-runtime-00.zip")
        try data.write(to:file)
        let item = WanRuntimeInstaller.FileRecord(path:path,size:UInt64(bytes.count),sha256:wrongHash ? String(repeating:"0",count:64) : WanRuntimeInstaller.digest(bytes))
        let shard = WanRuntimeInstaller.Shard(path:file.lastPathComponent,size:UInt64(data.count),sha256:WanRuntimeInstaller.digest(data),files:[item],sourceArchive:"fixture.zip")
        try body(root,file,shard)
    }
    func testAuthenticPackagingFormatAndResume() throws {
        try fixture(archive) { root,file,shard in
            try WanRuntimeInstaller.installShard(file,shard:shard,root:root)
            let installed=root.appendingPathComponent(path)
            XCTAssertEqual(try Data(contentsOf:installed),bytes)
            try WanRuntimeInstaller.installShard(file,shard:shard,root:root)
            XCTAssertEqual(try Data(contentsOf:installed),bytes)
            try Data(repeating:0,count:bytes.count).write(to:installed)
            XCTAssertThrowsError(try WanRuntimeInstaller.installShard(file,shard:shard,root:root))
            XCTAssertEqual(try Data(contentsOf:installed),Data(repeating:0,count:bytes.count))
        }
    }
    func testWrongHashAndUnexpectedZIPEntryNeverInstalled() throws {
        try fixture(archive,wrongHash:true) { root,file,shard in
            XCTAssertThrowsError(try WanRuntimeInstaller.installShard(file,shard:shard,root:root))
            XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent(path).path))
        }
        try fixture(unlistedArchive) { root,file,shard in
            XCTAssertThrowsError(try WanRuntimeInstaller.installShard(file,shard:shard,root:root))
            XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent(path).path))
            XCTAssertFalse(FileManager.default.fileExists(atPath:root.deletingLastPathComponent().appendingPathComponent("escape").path))
        }
    }
    func testDestinationSymlinkRefused() throws {
        try fixture(archive) { root,file,shard in
            let outside=root.deletingLastPathComponent().appendingPathComponent("outside",isDirectory:true)
            try FileManager.default.createDirectory(at:outside,withIntermediateDirectories:true)
            try FileManager.default.createSymbolicLink(at:root.appendingPathComponent("Block00.mlmodelc"),withDestinationURL:outside)
            XCTAssertThrowsError(try WanRuntimeInstaller.installShard(file,shard:shard,root:root))
            XCTAssertFalse(FileManager.default.fileExists(atPath:outside.appendingPathComponent("weights/weight.bin").path))
        }
    }
}
