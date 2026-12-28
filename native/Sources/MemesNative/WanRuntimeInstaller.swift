import Foundation
import CryptoKit
import ZIPFoundation

/// Installs only the pinned, verified runtime distribution. Model inference
/// remains offline; the caller supplies a folder with the exact ZIP shards.
public enum WanRuntimeInstaller {
    // Set from the completed, authenticated packaging run, not from a folder
    // the user selects. nil intentionally disables installation/generation.
    public static let pinnedDistributionSHA256: String? = "c4a9681f76db94600568c8e5d20b3ed46479a866ca8ce5052378b2af623bef1f"
    public static let pinnedResourceManifestSHA256: String? = "d7c4f4bec7dade10c0f9c2b03ce3d330324ef82842e720483b91368c2fcf9b76"
    public static var available: Bool { pinnedDistributionSHA256 != nil && pinnedResourceManifestSHA256 != nil }
    // Set only after the user authorizes a release containing verified public model assets.
    public static let pinnedReleaseTag: String? = "native-runtime-verified-staging"
    public static var downloadAvailable: Bool { available && pinnedReleaseTag != nil }
    struct AcquiredFile: Sendable {
        let url: URL
        let temporary: Bool
        func dispose() { if temporary { try? FileManager.default.removeItem(at:url) } }
    }
    typealias Fetch = @Sendable (String,UInt64) async throws -> AcquiredFile


    struct FileRecord: Codable, Equatable, Sendable {
        let path: String
        let size: UInt64
        let sha256: String
    }
    struct Shard: Codable, Sendable {
        let path: String
        let size: UInt64
        let sha256: String
        let files: [FileRecord]
        let sourceArchive: String
        var archive: FileRecord { FileRecord(path: path, size: size, sha256: sha256) }
    }
    struct Distribution: Codable, Sendable {
        let schema: Int
        let sourceRevision: String
        let converterRevision: String
        let shards: [Shard]
        let resourceManifest: FileRecord
        let notices: FileRecord
    }
    public struct Progress: Sendable {
        public let completedShards: Int
        public let totalShards: Int
        public let completedBytes: UInt64
        public let totalBytes: UInt64
    }
    static func error(_ description: String) -> WanClipGenerationError { .invalidManifest(description) }
    static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    static func validHash(_ s: String) -> Bool { s.utf8.count == 64 && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }
    static func safeParts(_ path: String) throws -> [String] {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= 255 && $0.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45,46,95].contains($0) } })
        else { throw error("unsafe runtime path") }
        return parts
    }
    static func nodeExists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path) || (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }
    static func safeTarget(root: URL, path: String) throws -> URL {
        let fm = FileManager.default
        let rootValues = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard rootValues.isDirectory == true && rootValues.isSymbolicLink != true else { throw error("unsafe model root") }
        var result = root
        for component in try safeParts(path) {
            result.appendPathComponent(component)
            if nodeExists(result) {
                guard (try? fm.destinationOfSymbolicLink(atPath: result.path)) == nil,
                      try result.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true
                else { throw error("symbolic link in runtime path") }
            }
        }
        return result
    }
    static func verifyFile(_ url: URL, _ record: FileRecord) throws {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, let n = values.fileSize,
              n >= 0, UInt64(n) == record.size, try ModelResourceManifest.digest(url) == record.sha256
        else { throw error("file SHA-256 or size mismatch: \(record.path)") }
    }
    static func validate(_ distribution: Distribution, _ resource: ModelResourceManifest) throws -> [FileRecord] {
        guard distribution.schema == 1, distribution.sourceRevision == ModelResourceManifest.pinnedModel,
              distribution.converterRevision == ModelResourceManifest.pinnedConverter,
              resource.schema == 1, resource.modelRevision == distribution.sourceRevision,
              resource.converterRevision == distribution.converterRevision,
              (1...64).contains(distribution.shards.count), (1...4096).contains(resource.files.count),
              distribution.resourceManifest.path == ModelResourceManifest.fileName,
              distribution.notices.path == "wan-runtime-notices.zip"
        else { throw error("unexpected runtime distribution") }
        var required = Set(Wan22Pipeline.requiredResourceNames()); required.insert("tokenizer.json")
        var paths: [String:FileRecord] = [:], represented = Set<String>(), modelFileCounts: [String:Int] = [:]
        for item in resource.files {
            let parts = try safeParts(item.path)
            let top = parts[0]
            guard required.contains(top), (top.hasSuffix(".mlmodelc") ? parts.count > 1 : parts.count == 1),
                  item.size > 0, item.size < 2_147_483_648, validHash(item.sha256), paths[item.path] == nil
            else { throw error("invalid runtime resource inventory") }
            let record = FileRecord(path: item.path, size: item.size, sha256: item.sha256)
            paths[item.path] = record; represented.insert(top); modelFileCounts[top,default:0] += 1
        }
        guard represented == required, modelFileCounts.allSatisfy({ !$0.key.hasSuffix(".mlmodelc") || $0.value > 1 })
        else { throw error("missing model bundle contents") }
        var seen = Set<String>(), archives = Set<String>(), sources = Set<String>()
        for (i,shard) in distribution.shards.enumerated() {
            guard shard.path == String(format:"wan-runtime-%02d.zip",i), archives.insert(shard.path).inserted,
                  shard.size > 0, shard.size < 2_147_483_648, validHash(shard.sha256), !shard.files.isEmpty,
                  sources.insert(shard.sourceArchive).inserted, (try safeParts(shard.sourceArchive)).count == 1
            else { throw error("invalid runtime shard inventory") }
            for f in shard.files {
                guard paths[f.path] == f, seen.insert(f.path).inserted else { throw error("duplicate or unknown shard file") }
            }
        }
        guard seen == Set(paths.keys), distribution.resourceManifest.size > 0, distribution.resourceManifest.size < 4_194_304,
              distribution.notices.size > 0, distribution.notices.size < 8_388_608,
              validHash(distribution.resourceManifest.sha256), validHash(distribution.notices.sha256)
        else { throw error("incomplete distribution inventory") }
        return resource.files.map { FileRecord(path:$0.path,size:$0.size,sha256:$0.sha256) }
    }
    // A previously validated archive can be resumed at file granularity.
    // Verify exact CRC, SHA-256, bounded size and path before atomic move.
    static func installShard(_ file: URL, shard: Shard, root: URL) throws {
        try verifyFile(file,shard.archive)
        let archive = try Archive(url:file,accessMode:.read)
        var expected: [String:FileRecord] = [:]
        for item in shard.files {
            _ = try safeParts(item.path)
            guard expected[item.path] == nil else { throw error("duplicate expected file") }
            expected[item.path] = item
        }
        var seen = Set<String>()
        for entry in archive {
            guard entry.type == .file, let record = expected[entry.path], entry.uncompressedSize == record.size,
                  seen.insert(entry.path).inserted else { throw error("unexpected ZIP entry") }
        }
        guard seen == Set(expected.keys) else { throw error("missing ZIP entries") }
        let fm = FileManager.default
        for entry in archive {
            try Task.checkCancellation()
            guard let record = expected[entry.path] else { throw error("unexpected ZIP entry") }
            let dest = try safeTarget(root:root,path:record.path)
            if nodeExists(dest) { try verifyFile(dest,record); continue }
            try fm.createDirectory(at:dest.deletingLastPathComponent(),withIntermediateDirectories:true)
            let temp = fm.temporaryDirectory.appendingPathComponent("wan-install-\(UUID().uuidString).tmp")
            guard fm.createFile(atPath:temp.path,contents:nil) else { throw error("could not stage runtime file") }
            defer { try? fm.removeItem(at:temp) }
            let handle = try FileHandle(forWritingTo:temp)
            do {
                var sha = SHA256(); var written: UInt64 = 0
                let crc = try archive.extract(entry,bufferSize:1<<20,skipCRC32:false) { bytes in
                    try Task.checkCancellation()
                    guard written <= record.size, UInt64(bytes.count) <= record.size-written else { throw error("ZIP expanded beyond declared size") }
                    try handle.write(contentsOf:bytes); sha.update(data:bytes); written += UInt64(bytes.count)
                }
                try handle.synchronize(); try handle.close()
                guard crc == entry.checksum, written == record.size,
                      sha.finalize().map({ String(format:"%02x",$0) }).joined() == record.sha256,
                      !nodeExists(dest) else { throw error("ZIP file checksum failed: \(record.path)") }
                try fm.moveItem(at:temp,to:dest)
            } catch { try? handle.close(); throw error }
        }
    }
    public static func install(from folder: URL, to modelRoot: URL, progress: @escaping @Sendable (Progress)->Void = { _ in }) async throws {
        try await install(to:modelRoot,remote:false,progress:progress) { name,_ in
            AcquiredFile(url:try safeTarget(root:folder,path:name),temporary:false)
        }
    }
    public static func download(to modelRoot: URL, progress: @escaping @Sendable (Progress)->Void = { _ in }) async throws {
        guard downloadAvailable, let tag=pinnedReleaseTag, (try safeParts(tag)).count == 1 else {
            throw error("The verified runtime download is not available yet.")
        }
        var base=URL(string:"https://github.com/crismunoz303/Memes-and-shi/releases/download/")!
        base.appendPathComponent(tag,isDirectory:true)
        let config=URLSessionConfiguration.ephemeral
        config.httpCookieStorage=nil; config.urlCache=nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.allowsCellularAccess=false; config.allowsExpensiveNetworkAccess=false
        config.timeoutIntervalForRequest=90; config.timeoutIntervalForResource=3600
        let session=URLSession(configuration:config)
        defer { session.finishTasksAndInvalidate() }
        try await install(to:modelRoot,remote:true,progress:progress) { [base] name,maxBytes in
            guard (try safeParts(name)).count == 1 else { throw error("invalid download filename") }
            try Task.checkCancellation()
            let (temp,response)=try await session.download(from:base.appendingPathComponent(name))
            let file=AcquiredFile(url:temp,temporary:true)
            do {
                try Task.checkCancellation()
                let values=try temp.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
                guard let http=response as? HTTPURLResponse,http.statusCode==200,
                      http.url?.scheme?.lowercased()=="https",let host=http.url?.host?.lowercased(),
                      ["github.com","release-assets.githubusercontent.com","objects.githubusercontent.com"].contains(host),
                      values.isRegularFile==true,values.isSymbolicLink != true,
                      let length=values.fileSize,length>0,UInt64(length)<=maxBytes
                else { throw error("runtime download failed size or response verification") }
                return file
            } catch { file.dispose();throw error }
        }
    }
    static func install(to modelRoot: URL, remote: Bool, progress: @escaping @Sendable (Progress)->Void,
                        fetch: Fetch) async throws {
        guard let distributionSHA = pinnedDistributionSHA256, let resourceSHA = pinnedResourceManifestSHA256 else {
            throw error("Verified FastWan distribution isn't ready yet.")
        }
        let fm = FileManager.default
        func loadIndex(_ name: String, _ sha: String) async throws -> Data {
            let file=try await fetch(name,4_194_303)
            defer { file.dispose() }
            let url=file.url
            let values = try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true, let n = values.fileSize, n > 0, n < 4_194_304 else { throw error("invalid distribution index") }
            let data = try Data(contentsOf:url)
            guard digest(data)==sha else { throw error("pinned distribution index SHA-256 mismatch") }
            return data
        }
        let distributionData = try await loadIndex("distribution-manifest.json",distributionSHA)
        let resourceData = try await loadIndex(ModelResourceManifest.fileName,resourceSHA)
        let distribution = try JSONDecoder().decode(Distribution.self,from:distributionData)
        let resource = try JSONDecoder().decode(ModelResourceManifest.self,from:resourceData)
        guard distribution.resourceManifest.sha256 == resourceSHA,
              distribution.resourceManifest.size == UInt64(resourceData.count) else { throw error("runtime manifest mismatch") }
        let all = try validate(distribution,resource)
        let root = modelRoot.appendingPathComponent("wan",isDirectory:true)
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        var missing: UInt64 = 0
        for item in all {
            let dest = try safeTarget(root:root,path:item.path)
            if !nodeExists(dest) { missing += item.size } else { try verifyFile(dest,item) }
        }
        // The network path retains only one compressed shard at a time.
        let temporaryBytes = remote && missing > 0 ? (distribution.shards.map(\.size).max() ?? 0) : 0
        if let free = try root.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
           free >= 0, UInt64(free) < missing + temporaryBytes + 300_000_000 { throw VideoProjectError.insufficientStorage }
        let total = all.reduce(UInt64(0)) { $0+$1.size }; var completed: UInt64 = 0
        for (i,shard) in distribution.shards.enumerated() {
            progress(Progress(completedShards:i,totalShards:distribution.shards.count,completedBytes:completed,totalBytes:total))
            // Complete, verified shards need not be copied or re-read from the provider.
            if !(try shard.files.allSatisfy({ nodeExists(try safeTarget(root:root,path:$0.path)) })) {
                let file=try await fetch(shard.path,shard.size)
                defer { file.dispose() }
                try installShard(file.url,shard:shard,root:root)
            }
            completed += shard.files.reduce(UInt64(0)) { $0+$1.size }
        }
        func installSmall(_ data: Data, _ dest: URL) throws {
            let temp = fm.temporaryDirectory.appendingPathComponent("wan-index-\(UUID().uuidString).tmp")
            defer { try? fm.removeItem(at:temp) }
            try data.write(to:temp,options:.withoutOverwriting)
            guard !nodeExists(dest) else { throw error("index destination changed") }
            try fm.moveItem(at:temp,to:dest)
        }
        let noticesDest = try safeTarget(root:root,path:distribution.notices.path)
        if !nodeExists(noticesDest) {
            let file=try await fetch(distribution.notices.path,distribution.notices.size)
            defer { file.dispose() }
            try verifyFile(file.url,distribution.notices)
            let data = try Data(contentsOf:file.url)
            guard digest(data)==distribution.notices.sha256 else { throw error("changed notices") }
            try installSmall(data,noticesDest)
        } else { try verifyFile(noticesDest,distribution.notices) }
        let manifestDest = try safeTarget(root:root,path:ModelResourceManifest.fileName)
        if nodeExists(manifestDest) { try verifyFile(manifestDest,distribution.resourceManifest) }
        else { try installSmall(resourceData,manifestDest) }
        let verified = try ModelResourceManifest.verify(root:root)
        guard verified==resourceSHA else { throw error("final runtime verification failed") }
        progress(Progress(completedShards:distribution.shards.count,totalShards:distribution.shards.count,completedBytes:total,totalBytes:total))
    }
}
