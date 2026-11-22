// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "NoTahoe",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "NoTahoeCore",
            targets: ["NoTahoeCore"]
        ),
        .executable(
            name: "NoTahoe",
            targets: ["NoTahoe"]
        )
    ],
    targets: [
        .target(
            name: "NoTahoeCore",
            path: "Sources/NoTahoeCore"
        ),
        .executableTarget(
            name: "NoTahoe",
            dependencies: ["NoTahoeCore"],
            path: "Sources/NoTahoe"
        ),
        .testTarget(
            name: "NoTahoeTests",
            dependencies: ["NoTahoeCore"],
            path: "Tests/NoTahoeTests"
        )
    ]
)
