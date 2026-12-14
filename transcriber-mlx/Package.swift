// swift-tools-version: 6.1
import PackageDescription

// The Compare Models helper for models that run on MLX. A package of its own because MLX's Metal
// shaders only compile with Xcode: `swift build` can't, and the app must still build without them.
// Build it with `make transcriber-mlx`.
let package = Package(
    name: "TranscriberMLX",
    platforms: [.macOS("26.0")],
    dependencies: [
        // Named explicitly so the dependency resolves whatever the checkout folder is called.
        .package(name: "TalkToMyMac", path: ".."),
        // Pinned to a commit because its releases lag far behind the models it supports.
        .package(url: "https://github.com/Blaizzy/mlx-audio-swift.git",
                 revision: "ea001a1087a813abd1d73d7267fb9f807bddb319"),
        .package(url: "https://github.com/huggingface/swift-huggingface.git", from: "1.0.1"),
    ],
    targets: [
        .executableTarget(
            name: "ttm-transcriber-mlx",
            dependencies: [
                .product(name: "TalkToMyMacCore", package: "TalkToMyMac"),
                .product(name: "TranscriberLoop", package: "TalkToMyMac"),
                .product(name: "MLXAudioSTT", package: "mlx-audio-swift"),
                .product(name: "HuggingFace", package: "swift-huggingface"),
            ]
        ),
    ]
)
