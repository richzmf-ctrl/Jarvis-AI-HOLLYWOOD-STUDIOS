// swift-tools-version:5.9
// J.A.R.V.I.S. AI Hollywood Studios — platform-independent core.
// JarvisCore compiles on iOS, macOS and Linux. The iOS app (App/) links it and
// adds the Apple-only media/AI layers (AVFoundation, Vision, Core ML, Foundation Models).
import PackageDescription

#if os(macOS)
// Apple hosts (Xcode / GitHub macOS runners): add the Core ML image-generation stack and Apple media layer.
let appleDependencies: [Package.Dependency] = [.package(url: "https://github.com/apple/ml-stable-diffusion.git", from: "1.1.0")]
let appleProducts: [Product] = [.library(name: "JarvisApple", targets: ["JarvisApple"]), .executable(name: "photoreal-demo", targets: ["photoreal-demo"]),
                                .executable(name: "world-demo", targets: ["world-demo"]), .executable(name: "cinema-demo", targets: ["cinema-demo"])]
let appleTargets: [Target] = [
    .target(name: "JarvisApple", dependencies: ["JarvisCore", .product(name: "StableDiffusion", package: "ml-stable-diffusion")], path: "Sources/JarvisApple"),
    .executableTarget(name: "photoreal-demo", dependencies: ["JarvisApple", "JarvisCore"], path: "Sources/photoreal-demo"),
    .executableTarget(name: "world-demo", dependencies: ["JarvisApple", "JarvisCore"], path: "Sources/world-demo"),
    .executableTarget(name: "cinema-demo", dependencies: ["JarvisApple", "JarvisCore"], path: "Sources/cinema-demo"),
]
#else
let appleDependencies: [Package.Dependency] = []
let appleProducts: [Product] = []
let appleTargets: [Target] = []
#endif

let package = Package(
    name: "JarvisStudios",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: appleProducts + [
        .library(name: "JarvisCore", targets: ["JarvisCore"]),
        .executable(name: "jarvis-cli", targets: ["jarvis-cli"]),
    ],
    dependencies: appleDependencies,
    targets: appleTargets + [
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
