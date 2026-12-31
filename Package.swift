// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "KeyBox",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "KeyBoxCore", targets: ["KeyBoxCore"]),
        .executable(name: "KeyBox", targets: ["KeyBox"])
    ],
    targets: [
        .target(
            name: "KeyBoxCore",
            path: "Sources/KeyBoxCore"
        ),
        .executableTarget(
            name: "KeyBox",
            dependencies: ["KeyBoxCore"],
            path: "Sources/KeyBoxApp"
        ),
        .testTarget(
            name: "KeyBoxCoreTests",
            dependencies: ["KeyBoxCore"],
            path: "Tests/KeyBoxCoreTests"
        )
    ]
)
