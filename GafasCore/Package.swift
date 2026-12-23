// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "GafasCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "GafasCore", targets: ["GafasCore"])],
    targets: [
        .target(name: "GafasCore"),
        .testTarget(name: "GafasCoreTests", dependencies: ["GafasCore"]),
    ]
)
