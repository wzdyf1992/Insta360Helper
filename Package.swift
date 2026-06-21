// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Insta360LunaHelper",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(
            name: "LunaCore",
            targets: ["LunaCore"]
        ),
        .executable(
            name: "Insta360Helper",
            targets: ["LunaHelperApp"]
        ),
    ],
    targets: [
        .target(
            name: "LunaCore"
        ),
        .executableTarget(
            name: "LunaHelperApp",
            dependencies: ["LunaCore"]
        ),
        .testTarget(
            name: "LunaCoreTests",
            dependencies: ["LunaCore"]
        ),
        .testTarget(
            name: "LunaHelperAppTests",
            dependencies: ["LunaHelperApp", "LunaCore"]
        ),
    ]
)
