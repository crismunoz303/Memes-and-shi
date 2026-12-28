import Foundation
import CryptoKit

public struct ModelResourceManifest: Codable, Sendable {
    public struct Entry: Codable, Sendable {
        public let path: String
        public let size: UInt64
        public let sha256: String
    }
    public let schema: Int
    public let modelRevision: String
    public let converterRevision: String
    public let files: [Entry]
    public static let fileName = "resource-manifest.json"
    public static let pinnedModel = "3e187042a324f6f5fb68fd22110a78725253de8f"
    public static let pinnedConverter = "a3b157ce8bab26a6690a9ad6169deaeca9d3110a"

    static func digest(_ url: URL) throws -> String {
        let f = try FileHandle(forReadingFrom: url)
        defer { try? f.close() }
        var hash = SHA256()
        while let data = try f.read(upToCount: 1 << 20), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func fingerprint(root: URL) throws -> String {
        try digest(root.appendingPathComponent(fileName))
    }

    /// All runtime files must be present and match the generated resource
    /// manifest. Verify before model loading, not only a directory-name check.
    @discardableResult
    public static func verify(root: URL) throws -> String {
        let manifestURL = root.appendingPathComponent(fileName)
        let manifest = try JSONDecoder().decode(Self.self, from: Data(contentsOf: manifestURL))
        guard manifest.schema == 1, manifest.modelRevision == pinnedModel,
              manifest.converterRevision == pinnedConverter, !manifest.files.isEmpty
        else { throw WanClipGenerationError.invalidManifest("wrong model revision") }
        var required = Set(Wan22Pipeline.requiredResourceNames())
        required.insert("tokenizer.json")
        var represented = Set<String>()
        var paths = Set<String>()
        for entry in manifest.files {
            let parts = entry.path.split(separator: "/", omittingEmptySubsequences: false)
            guard !parts.isEmpty,
                  parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\\") }),
                  let first = parts.first, required.contains(String(first)),
                  paths.insert(entry.path).inserted,
                  entry.sha256.count == 64, entry.sha256.allSatisfy({ $0.isHexDigit && !$0.isUppercase })
            else { throw WanClipGenerationError.invalidManifest("unexpected asset path") }
            represented.insert(String(first))
            var target = root
            for part in parts {
                target = target.appendingPathComponent(String(part))
                let rv = try target.resourceValues(forKeys: [.isSymbolicLinkKey])
                guard rv.isSymbolicLink != true else { throw WanClipGenerationError.invalidManifest("symbolic link") }
            }
            let v = try target.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard v.isRegularFile == true, let bytes = v.fileSize, bytes >= 0,
                  UInt64(bytes) == entry.size,
                  try digest(target) == entry.sha256
            else { throw WanClipGenerationError.invalidManifest("checksum mismatch: \(entry.path)") }
        }
        guard represented == required else { throw WanClipGenerationError.invalidManifest("incomplete asset inventory") }
        let fm = FileManager.default
        // Disallow undeclared files inside any model bundle because Core ML
        // may open them at runtime. Non-runtime notices can exist at root.
        for name in required where name.hasSuffix(".mlmodelc") {
            let dir = root.appendingPathComponent(name, isDirectory: true)
            guard let e = fm.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            else { throw WanClipGenerationError.invalidManifest(name) }
            let components = dir.resolvingSymlinksInPath().standardizedFileURL.pathComponents
            for case let file as URL in e {
                let v = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard v.isSymbolicLink != true else { throw WanClipGenerationError.invalidManifest("symbolic link") }
                if v.isRegularFile == true {
                    let child = file.resolvingSymlinksInPath().standardizedFileURL.pathComponents
                    guard child.starts(with: components), child.count > components.count else {
                        throw WanClipGenerationError.invalidManifest("model asset outside bundle")
                    }
                    let path = child.dropFirst(components.count).joined(separator: "/")
                    guard paths.contains(name + "/" + path) else { throw WanClipGenerationError.invalidManifest("undeclared model file") }
                }
            }
        }
        return try digest(manifestURL)
    }
}
