// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "MemesNative",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "MemesNative", targets: ["MemesNative"])],
    dependencies: [.package(url: "https://github.com/john-rocky/CoreML-LLM", branch: "main")],
    targets: [.target(name: "MemesNative", dependencies: [.product(name: "CoreMLLLM", package: "CoreML-LLM")])]
)
