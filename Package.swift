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
        .testTarget(
            name: "DeyisCoreTests",
            dependencies: ["DeyisCore"]
        ),
    ]
)
