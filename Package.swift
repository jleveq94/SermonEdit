// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SermonEdit",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "SermonEdit",
            path: "Sources/SermonEdit"
        ),
        .testTarget(
            name: "SermonEditTests",
            dependencies: ["SermonEdit"],
            path: "Tests/SermonEditTests"
        ),
    ]
)
