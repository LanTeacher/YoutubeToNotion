// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "YoutubeToNotion",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(
            url: "https://github.com/FluidInference/FluidAudio",
            revision: "f63d74fb7df5985c618027ec70517c94623eda07",
            traits: ["Diarizer"]
        ),
    ],
    targets: [
        .executableTarget(
            name: "YoutubeToNotion",
            dependencies: [
                .product(name: "FluidAudio", package: "FluidAudio"),
            ],
            path: "YoutubeToNotion",
            resources: [
                .copy("Resources/Binaries"),
            ]
        ),
        .executableTarget(
            name: "OfflineProbe",
            dependencies: [
                .product(name: "FluidAudio", package: "FluidAudio"),
            ],
            path: "OfflineProbe"
        ),
        .executableTarget(
            name: "BenchTool",
            dependencies: [
                .product(name: "FluidAudio", package: "FluidAudio"),
            ],
            path: "BenchTool"
        ),
    ]
)
