// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AppuntiLive",
    defaultLocalization: "it",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "AppuntiLiveCore",
            targets: ["AppuntiLiveCore"]
        ),
        .executable(
            name: "AppuntiLive",
            targets: ["AppuntiLiveApp"]
        )
    ],
    dependencies: [
        .package(
            url: "https://github.com/FluidInference/FluidAudio.git",
            from: "0.18.5",
            traits: ["Diarizer"]
        ),
        .package(
            url: "https://github.com/argmaxinc/WhisperKit.git",
            from: "1.1.1"
        )
    ],
    targets: [
        .target(
            name: "AppuntiLiveCore",
            dependencies: [
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "WhisperKit", package: "WhisperKit")
            ],
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox")
            ]
        ),
        .executableTarget(
            name: "AppuntiLiveApp",
            dependencies: ["AppuntiLiveCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "AppuntiLiveCoreTests",
            dependencies: ["AppuntiLiveCore"]
        )
    ]
)
