// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PsstCore",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
    ],
    products: [
        .library(name: "PsstCore", targets: ["PsstCore"]),
    ],
    targets: [
        .target(name: "PsstCore"),
        .testTarget(name: "PsstCoreTests", dependencies: ["PsstCore"]),
    ]
)
