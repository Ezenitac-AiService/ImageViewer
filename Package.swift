// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "ImageViewer",
    defaultLocalization: "ko",
    platforms: [
        .macOS("27.3"),
    ],
    products: [
        .library(name: "ImageViewerCore", targets: ["ImageViewerCore"]),
        .executable(name: "ImageViewerMacApp", targets: ["ImageViewerMacApp"]),
        .executable(name: "ImageViewerDecoderService", targets: ["ImageViewerDecoderService"]),
        .executable(name: "ImageViewerFileReaderService", targets: ["ImageViewerFileReaderService"]),
    ],
    dependencies: [],
    targets: [
        .target(
            name: "ImageViewerCore",
            dependencies: [],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        .executableTarget(
            name: "ImageViewerMacApp",
            dependencies: ["ImageViewerCore"],
            resources: [
                .process("Resources"),
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        .executableTarget(
            name: "ImageViewerDecoderService",
            dependencies: ["ImageViewerCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        .executableTarget(
            name: "ImageViewerFileReaderService",
            dependencies: ["ImageViewerCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        .testTarget(
            name: "ImageViewerCoreTests",
            dependencies: ["ImageViewerCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        .testTarget(
            name: "ImageViewerMacAppTests",
            dependencies: ["ImageViewerCore", "ImageViewerMacApp", "ImageViewerDecoderService"],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        .testTarget(
            name: "ImageViewerPerfTests",
            dependencies: ["ImageViewerCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
    ]
)
