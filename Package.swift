// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Deyis",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "DeyisCore",
            targets: ["DeyisCore"]
        ),
        .library(
            name: "DeyisUI",
            targets: ["DeyisUI"]
        ),
    ],
    dependencies: [],
    targets: [
        .target(
            name: "DeyisCore",
            dependencies: [],
            resources: [
                .process("Resources"),
            ]
        ),
        .target(
            name: "DeyisUI",
            dependencies: ["DeyisCore"]
        ),
        .testTarget(
            name: "DeyisCoreTests",
            dependencies: ["DeyisCore"]
        ),
        .testTarget(
            name: "DeyisUITests",
            dependencies: ["DeyisUI", "DeyisCore"]
        ),
    ]
)
