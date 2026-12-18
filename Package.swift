// swift-tools-version: 6.2
// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi

import PackageDescription

let package = Package(
    name: "spfk-image",
    platforms: [.macOS(.v15), .iOS(.v18),],
    products: [
        .library(
            name: "SPFKImage",
            targets: ["SPFKImage",]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/ryanfrancesconi/spfk-base", from: "1.10.0"),
        .package(url: "https://github.com/ryanfrancesconi/spfk-filesystem", from: "1.16.0"),
        .package(url: "https://github.com/ryanfrancesconi/spfk-metadata-image", from: "2.0.0"),
        .package(url: "https://github.com/ryanfrancesconi/spfk-testing", from: "1.10.0"),
        .package(url: "https://github.com/ryanfrancesconi/spfk-visual-base", from: "1.0.0"),
    ],
    targets: [
        .target(
            name: "SPFKImage",
            dependencies: [
                .product(name: "SPFKBase", package: "spfk-base"),
                .product(name: "SPFKFileSystem", package: "spfk-filesystem"),
                .product(name: "SPFKMetadataImage", package: "spfk-metadata-image", condition: .when(platforms: [.macOS])),
                .product(name: "SPFKVisualBase", package: "spfk-visual-base"),
            ]
        ),
        .testTarget(
            name: "SPFKImageTests",
            dependencies: [
                .targetItem(name: "SPFKImage", condition: nil),
                .product(name: "SPFKFileSystem", package: "spfk-filesystem"),
                .product(name: "SPFKMetadataImage", package: "spfk-metadata-image", condition: .when(platforms: [.macOS])),
                .product(name: "SPFKTesting", package: "spfk-testing"),
                .product(name: "SPFKBaseTesting", package: "spfk-base"),
            ]
        ),
    ]
)
