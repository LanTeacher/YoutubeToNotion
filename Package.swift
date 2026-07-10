// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "YoutubeToNotion",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(
            url: "https://github.com/argmaxinc/argmax-oss-swift",
            from: "1.0.0"
        ),
    ],
    targets: [
        .executableTarget(
            name: "YoutubeToNotion",
            dependencies: [
                .product(name: "WhisperKit", package: "argmax-oss-swift"),
                .product(name: "SpeakerKit", package: "argmax-oss-swift"),
            ],
            path: "YoutubeToNotion",
            resources: [
                .copy("Resources/Binaries"),
            ]
        ),
        .executableTarget(
            name: "BenchTool",
            dependencies: [
                .product(name: "WhisperKit", package: "argmax-oss-swift"),
            ],
            path: "BenchTool"
        ),
    ]
)
