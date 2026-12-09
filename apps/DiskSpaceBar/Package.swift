// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "DiskSpaceBar",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "DiskSpaceBar", targets: ["DiskSpaceBar"])
    ],
    targets: [
        .executableTarget(
            name: "DiskSpaceBar",
            path: "Sources/DiskSpaceBar"
        ),
        .testTarget(
            name: "DiskSpaceBarTests",
            dependencies: ["DiskSpaceBar"],
            path: "Tests/DiskSpaceBarTests"
        )
    ]
)
