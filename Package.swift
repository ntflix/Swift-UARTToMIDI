// swift-tools-version: 6.3
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "ALSAMIDISource",
    products: [
        .executable(name: "ALSAMIDISource", targets: ["ALSAMIDISource"])
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.2.0"),
        .package(url: "https://github.com/orchetect/swift-midi.git", from: "1.0.0"),
    ],
    targets: [
        .executableTarget(
            name: "ALSAMIDISource",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "SwiftMIDI", package: "swift-midi"),
            ]
        ),
        .testTarget(
            name: "ALSAMIDISourceTests",
            dependencies: ["ALSAMIDISource"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
