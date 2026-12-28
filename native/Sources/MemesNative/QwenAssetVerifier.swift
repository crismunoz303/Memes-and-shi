import Foundation

/// The exact public Qwen package and tokenizer revisions selected for this app.
/// These expected values were derived from pinned Hugging Face LFS SHA-256
/// metadata or SHA-256 of small git blobs whose Git object IDs were verified.
public enum QwenAssetVerifier {
    struct Entry {
        let folder: String
        let path: String
        let size: UInt64
        let sha256: String
    }
    static let entries: [Entry] = [
        Entry(folder: "qwen", path: "qwen3_vl_2b_stateful_chunks/chunk_0.mlpackage/Data/com.apple.CoreML/model.mlmodel", size: 499147, sha256: "3ec26f9b0f9c40e23057c4c834c02a001b0f34c8d313d105c83316ed696666bb"),
        Entry(folder: "qwen", path: "qwen3_vl_2b_stateful_chunks/chunk_0.mlpackage/Data/com.apple.CoreML/weights/weight.bin", size: 352411200, sha256: "6306d86150337467b6cbbc19bc641590c8e5142ff5de090019d7d281628b53d3"),
        Entry(folder: "qwen", path: "qwen3_vl_2b_stateful_chunks/chunk_0.mlpackage/Manifest.json", size: 617, sha256: "630b03e306be9e1bd974b3ff834b88d6cc66a84fc399f02d9139c00708305220"),
        Entry(folder: "qwen", path: "qwen3_vl_2b_stateful_chunks/chunk_0_vision.mlpackage/Data/com.apple.CoreML/model.mlmodel", size: 504552, sha256: "922e2541378979ea32e5b8ea38ff38c4aea68b2bae5a664d197986717661bdb2"),
        Entry(folder: "qwen", path: "qwen3_vl_2b_stateful_chunks/chunk_0_vision.mlpackage/Data/com.apple.CoreML/weights/weight.bin", size: 352411200, sha256: "6306d86150337467b6cbbc19bc641590c8e5142ff5de090019d7d281628b53d3"),
        Entry(folder: "qwen", path: "qwen3_vl_2b_stateful_chunks/chunk_0_vision.mlpackage/Manifest.json", size: 617, sha256: "9e2173e67d226c2fc3f07571a2c6c4cfb2b2c0cd5b9fb62a95d778a1162f9a33"),
        Entry(folder: "qwen", path: "qwen3_vl_2b_stateful_chunks/chunk_1.mlpackage/Data/com.apple.CoreML/model.mlmodel", size: 499147, sha256: "3ec26f9b0f9c40e23057c4c834c02a001b0f34c8d313d105c83316ed696666bb"),
        Entry(folder: "qwen", path: "qwen3_vl_2b_stateful_chunks/chunk_1.mlpackage/Data/com.apple.CoreML/weights/weight.bin", size: 352411200, sha256: "b7b4548025367e2a19a934c9f68da52b7d8046668f9d2cb13125fe50b16e3c32"),
        Entry(folder: "qwen", path: "qwen3_vl_2b_stateful_chunks/chunk_1.mlpackage/Manifest.json", size: 617, sha256: "e4d45178dd793d9198c239de38987a2645bc689557e29f0d0e417592ca028f9f"),
        Entry(folder: "qwen", path: "qwen3_vl_2b_stateful_chunks/chunk_2.mlpackage/Data/com.apple.CoreML/model.mlmodel", size: 499147, sha256: "3ec26f9b0f9c40e23057c4c834c02a001b0f34c8d313d105c83316ed696666bb"),
        Entry(folder: "qwen", path: "qwen3_vl_2b_stateful_chunks/chunk_2.mlpackage/Data/com.apple.CoreML/weights/weight.bin", size: 352411200, sha256: "85ca9cce78e22e7ea76b4a1eeae380254b27efb02e41641e720e5dd6711a7ce4"),
        Entry(folder: "qwen", path: "qwen3_vl_2b_stateful_chunks/chunk_2.mlpackage/Manifest.json", size: 617, sha256: "43541d3a60af4c29481071de50bab7226590bce18c0ffc00f2805365101a9b7d"),
        Entry(folder: "qwen", path: "qwen3_vl_2b_stateful_chunks/chunk_3.mlpackage/Data/com.apple.CoreML/model.mlmodel", size: 499147, sha256: "3ec26f9b0f9c40e23057c4c834c02a001b0f34c8d313d105c83316ed696666bb"),
        Entry(folder: "qwen", path: "qwen3_vl_2b_stateful_chunks/chunk_3.mlpackage/Data/com.apple.CoreML/weights/weight.bin", size: 352411200, sha256: "8cd819edad0ac2509d7c6448e33caa06417d1fdd5eaa322a66514dadbc09964e"),
        Entry(folder: "qwen", path: "qwen3_vl_2b_stateful_chunks/chunk_3.mlpackage/Manifest.json", size: 617, sha256: "c77b30e743440b5ab5ad57c20434c1897f0a39477249e88eb6363d24387185e7"),
        Entry(folder: "qwen", path: "qwen3_vl_2b_stateful_chunks/chunk_head.mlpackage/Data/com.apple.CoreML/model.mlmodel", size: 5494, sha256: "e3e34840fcebbbfc6c73bee47e627e5919772f0b3b802c67b4b20e2c0dc965a8"),
        Entry(folder: "qwen", path: "qwen3_vl_2b_stateful_chunks/chunk_head.mlpackage/Data/com.apple.CoreML/weights/weight.bin", size: 311169792, sha256: "1147f6c97ee605de100fb71148715c2bd459b809f9fadadf617d0e9e44924686"),
        Entry(folder: "qwen", path: "qwen3_vl_2b_stateful_chunks/chunk_head.mlpackage/Manifest.json", size: 617, sha256: "5e6c5ea702e84da1ed483d02c0df682f2638416d00c6318a5d29ae675ec2f917"),
        Entry(folder: "qwen", path: "qwen3_vl_2b_stateful_chunks/embed_weight.bin", size: 622329856, sha256: "80a4c412dd8905216d165d7f23e88fb4f0bc14e8137198bcea8da67222643d6c"),
        Entry(folder: "qwen", path: "qwen3_vl_2b_vision/vision.mlpackage/Data/com.apple.CoreML/model.mlmodel", size: 395493, sha256: "5395ec7c29ced806eb36f407c178883c996aeaa921c58d099876490da1b872d3"),
        Entry(folder: "qwen", path: "qwen3_vl_2b_vision/vision.mlpackage/Data/com.apple.CoreML/weights/weight.bin", size: 405955200, sha256: "cb10ec602e6bc9870b5b671f23c880676d010b0f6fe1402516f930d7dc944fd1"),
        Entry(folder: "qwen", path: "qwen3_vl_2b_vision/vision.mlpackage/Manifest.json", size: 617, sha256: "a6a41b3c0842bf03a66597346c3a1fcc872694eaa3f48c62ee0cdced0e74b754"),
        Entry(folder: "qwen-tokenizer", path: "chat_template.json", size: 5502, sha256: "6f8a6a55027e3da5160105556cda5dd69f6423f1c32645f6730d32de7773d0c4"),
        Entry(folder: "qwen-tokenizer", path: "config.json", size: 1505, sha256: "bec4b3d446efa05807365c9e1cec03ac590836879d02f3a6da879971154bdd3b"),
        Entry(folder: "qwen-tokenizer", path: "merges.txt", size: 1671839, sha256: "599bab54075088774b1733fde865d5bd747cbcc7a547c5bc12610e874e26f5e3"),
        Entry(folder: "qwen-tokenizer", path: "tokenizer.json", size: 7032403, sha256: "a5d85b6dcc535e6b93115a9ef287e6132fdbf30270da6218194ba742261173c7"),
        Entry(folder: "qwen-tokenizer", path: "tokenizer_config.json", size: 10868, sha256: "c2da771801886ad9ae98181793ffd3dfb7f1af30f6f7c6a4e15d7dbba52e2399"),
        Entry(folder: "qwen-tokenizer", path: "vocab.json", size: 2776833, sha256: "ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910"),
    ]

    public static func verify(modelDirectory: URL, tokenizerDirectory: URL) throws {
        try verifyDirectory(modelDirectory, entries: entries.filter { $0.folder == "qwen" })
        try verifyDirectory(tokenizerDirectory, entries: entries.filter { $0.folder == "qwen-tokenizer" })
    }

    static func verifyDirectory(_ root: URL, entries: [Entry]) throws {
        let fm = FileManager.default
        let rootValues = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
            throw QwenAnalysisError.unavailable("Invalid Qwen model location.")
        }
        let expected = Set(entries.map(\.path))
        let rootComponents = root.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let allowedDirectories = Set(expected.flatMap { path -> [String] in
            let components = path.split(separator: "/")
            return (1..<components.count).map { components.prefix($0).joined(separator: "/") }
        })
        var observed = Set<String>()
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]) else {
            throw QwenAnalysisError.unavailable("Could not read the Qwen model folder.")
        }
        for case let item as URL in e {
            let v = try item.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
            guard v.isSymbolicLink != true else { throw QwenAnalysisError.unavailable("Unexpected symbolic link in Qwen assets.") }
            // Apple's enumerator may return /private/var while the selected
            // root is /var. Normalize the ancestor before comparing components.
            let components = item.resolvingSymlinksInPath().standardizedFileURL.pathComponents
            guard components.starts(with: rootComponents), components.count > rootComponents.count else {
                throw QwenAnalysisError.unavailable("Qwen asset escaped the selected folder.")
            }
            let path = components.dropFirst(rootComponents.count).joined(separator: "/")
            if v.isRegularFile == true {
                // Do not let unverified compiled bundles or arbitrary tokenizer
                // configuration shadow the selected source package.
                guard expected.contains(path) else { throw QwenAnalysisError.unavailable("Unlisted Qwen asset: \(path)") }
                observed.insert(path)
            } else if v.isDirectory == true {
                guard allowedDirectories.contains(path) else { throw QwenAnalysisError.unavailable("Unlisted Qwen directory: \(path)") }
            } else {
                throw QwenAnalysisError.unavailable("Unexpected Qwen asset type: \(path)")
            }
        }
        guard expected == observed else { throw QwenAnalysisError.unavailable("The pinned Qwen model or tokenizer is incomplete.") }
        for entry in entries {
            try Task.checkCancellation()
            let target = root.appendingPathComponent(entry.path)
            let v = try target.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard v.isRegularFile == true, let size = v.fileSize, size >= 0,
                  UInt64(size) == entry.size, try ModelResourceManifest.digest(target) == entry.sha256 else {
                throw QwenAnalysisError.unavailable("Qwen resource checksum mismatch: \(entry.path)")
            }
        }
    }
}
