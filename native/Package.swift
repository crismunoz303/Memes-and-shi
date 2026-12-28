// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MemesNative",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "MemesNative", targets: ["MemesNative"]),
        .executable(name: "QwenVisionProbe", targets: ["QwenVisionProbe"])
    ],
    dependencies: [
        .package(url: "https://github.com/john-rocky/CoreML-LLM", revision: "5fee6c16bda1a0632f8d70821ca52aed6bab9590"),
        .package(url: "https://github.com/huggingface/swift-transformers", exact: "1.3.0"),
        .package(url: "https://github.com/weichsel/ZIPFoundation", revision: "22787ffb59de99e5dc1fbfe80b19c97a904ad48d")
    ],
    targets: [
        .target(name: "MemesNative", dependencies: [
            .product(name: "CoreMLLLM", package: "CoreML-LLM"),
            .product(name: "Tokenizers", package: "swift-transformers"),
            .product(name: "ZIPFoundation", package: "ZIPFoundation")
        ], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "QwenVisionProbe", dependencies: ["MemesNative"],
            swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "MemesNativeTests", dependencies: ["MemesNative"],
            swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
