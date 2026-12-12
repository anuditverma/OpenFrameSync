// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OpenFrameSync",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "OpenFrameSync"),
        .executableTarget(
            name: "PexarPTP",
            cSettings: [.unsafeFlags(["-fobjc-arc"])],
            linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("ImageCaptureCore"), .linkedFramework("ImageIO"), .linkedFramework("IOKit")]
        ),
        .testTarget(name: "OpenFrameSyncTests", dependencies: ["OpenFrameSync"]),
    ]
)
