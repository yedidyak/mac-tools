// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "SlotBar",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "SlotBar", targets: ["SlotBar"])
    ],
    targets: [
        .executableTarget(
            name: "SlotBar",
            path: "Sources/SlotBar",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
