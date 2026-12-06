// swift-tools-version:5.9
// J.A.R.V.I.S. AI Hollywood Studios — platform-independent core.
// JarvisCore compiles on iOS, macOS and Linux. The iOS app (App/) links it and
// adds the Apple-only media/AI layers (AVFoundation, Vision, Core ML, Foundation Models).
import PackageDescription

let package = Package(
    name: "JarvisStudios",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "JarvisCore", targets: ["JarvisCore"]),
        .executable(name: "jarvis-cli", targets: ["jarvis-cli"]),
    ],
    targets: [
        .systemLibrary(name: "CSQLite", path: "Sources/CSQLite"),
        .target(
            name: "JarvisCore",
            dependencies: [.target(name: "CSQLite", condition: .when(platforms: [.linux]))],
            path: "Sources/JarvisCore"
        ),
        .executableTarget(name: "jarvis-cli", dependencies: ["JarvisCore"], path: "Sources/jarvis-cli"),
        .testTarget(
            name: "JarvisCoreTests",
            dependencies: ["JarvisCore"],
            path: "Tests/JarvisCoreTests",
            resources: [.copy("Fixtures")]
        ),
    ]
)
