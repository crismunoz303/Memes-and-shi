import Foundation

/// Explicit one-time download of the exact public weights selected for this
/// project. No reference media, credentials, or inference requests are sent.
public enum QwenAssetInstaller {
    public struct Progress: Sendable {
        public let completedFiles: Int
        public let totalFiles: Int
        public let completedBytes: UInt64
        public let totalBytes: UInt64
        public let currentFile: String
    }

    private static func source(_ entry: QwenAssetVerifier.Entry) -> URL? {
        let repository: String
        let revision: String
        switch entry.folder {
        case "qwen":
            repository = "mlboydaisuke/qwen3-vl-2b-stateful-coreml"
            revision = "d6b9724596491d268b1688ef606263be2471563f"
        case "qwen-tokenizer":
            repository = "Qwen/Qwen3-VL-2B-Instruct"
            revision = "89644892e4d85e24eaac8bacfd4f463576704203"
        default: return nil
        }
        var url = URL(string: "https://huggingface.co")!
        for part in (repository + "/resolve/" + revision + "/" + entry.path).split(separator: "/") {
            url.appendPathComponent(String(part))
        }
        return url
    }

    private static func target(root: URL, entry: QwenAssetVerifier.Entry) throws -> URL {
        var url = root
        let parts = [entry.folder] + entry.path.split(separator: "/").map(String.init)
        for part in parts {
            guard part != "." && part != ".." && !part.contains("/") && !part.contains("\\") else {
                throw QwenAnalysisError.unavailable("Unsafe model asset path.")
            }
            url.appendPathComponent(part)
            if FileManager.default.fileExists(atPath: url.path) {
                let v = try url.resourceValues(forKeys: [.isSymbolicLinkKey])
                guard v.isSymbolicLink != true else {
                    throw QwenAnalysisError.unavailable("Symbolic links are not supported in model folders.")
                }
            }
        }
        return url
    }

    private static func matches(_ url: URL, entry: QwenAssetVerifier.Entry) throws -> Bool {
        let vals = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard vals.isRegularFile == true, vals.isSymbolicLink != true,
              let bytes = vals.fileSize, bytes >= 0, UInt64(bytes) == entry.size else { return false }
        return try ModelResourceManifest.digest(url) == entry.sha256
    }

    static func installEntry(root: URL, entry: QwenAssetVerifier.Entry,
                             fetch: (URL) async throws -> (URL, URLResponse)) async throws {
        let fm = FileManager.default
        try Task.checkCancellation()
        let dest = try target(root: root, entry: entry)
        if fm.fileExists(atPath: dest.path) {
            guard try matches(dest, entry: entry) else {
                throw QwenAnalysisError.unavailable("Existing model file failed verification. Move it aside and retry: \(entry.path)")
            }
            return
        }
        guard let request = source(entry) else { throw QwenAnalysisError.unavailable("Unknown model repository.") }
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        let (temp, response) = try await fetch(request)
        defer { try? fm.removeItem(at: temp) }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme?.lowercased() == "https",
              try matches(temp, entry: entry) else {
            throw QwenAnalysisError.unavailable("Downloaded asset did not match the pinned file: \(entry.path)")
        }
        // Never replace an existing model file. A failed or cancelled download
        // leaves verified prior files alone and can resume at this file later.
        guard !fm.fileExists(atPath: dest.path) else {
            throw QwenAnalysisError.unavailable("Destination changed during download.")
        }
        try fm.moveItem(at: temp, to: dest)
    }

    public static func install(root: URL, progress: @escaping @Sendable (Progress) -> Void = { _ in }) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let rootValues = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
            throw QwenAnalysisError.unavailable("Invalid local model folder.")
        }
        let entries = QwenAssetVerifier.entries
        let total = entries.reduce(UInt64(0)) { $0 + $1.size }
        var missing: UInt64 = 0
        for e in entries {
            if !fm.fileExists(atPath: try target(root: root, entry: e).path) { missing += e.size }
        }
        let required = missing + (missing > 0 ? 300_000_000 : 0)
        if let free = try root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
           free >= 0, UInt64(free) < required {
            throw VideoProjectError.insufficientStorage
        }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.allowsCellularAccess = false
        config.allowsExpensiveNetworkAccess = false
        config.timeoutIntervalForRequest = 90
        config.timeoutIntervalForResource = 60 * 60
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        var bytes: UInt64 = 0
        for (i,e) in entries.enumerated() {
            progress(Progress(completedFiles: i, totalFiles: entries.count, completedBytes: bytes, totalBytes: total, currentFile: e.path))
            try await installEntry(root: root, entry: e) { url in
                try await session.download(from: url)
            }
            bytes += e.size
        }
        try QwenAssetVerifier.verify(modelDirectory: root.appendingPathComponent("qwen"),
                                     tokenizerDirectory: root.appendingPathComponent("qwen-tokenizer"))
        progress(Progress(completedFiles: entries.count, totalFiles: entries.count, completedBytes: total, totalBytes: total, currentFile: "Verified"))
    }
}
