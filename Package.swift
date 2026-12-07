// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "OrcaHUD",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "OrcaHUDCore", targets: ["OrcaHUDCore"]),
        .executable(name: "OrcaHUD", targets: ["OrcaHUD"])
    ],
    targets: [
        .target(
            name: "OrcaHUDCore",
            path: "Sources/OrcaHUDCore"
        ),
        .executableTarget(
            name: "OrcaHUD",
            dependencies: ["OrcaHUDCore"],
            path: "Sources/OrcaHUD"
        ),
        .testTarget(
            name: "OrcaHUDTests",
            dependencies: ["OrcaHUDCore"],
            path: "Tests/OrcaHUDTests"
        )
    ]
)
