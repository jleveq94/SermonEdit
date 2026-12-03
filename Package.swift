// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SermonEdit",
    platforms: [.macOS(.v14)],
    targets: [
        // LAME 3.100 MP3 encoder (LGPL), encoder part only, built from source.
        .target(
            name: "CLame",
            path: "Sources/CLame",
            exclude: ["COPYING.LGPL"],
            publicHeadersPath: "include",
            cSettings: [
                .define("HAVE_CONFIG_H"),
                .define("NDEBUG"),
                .headerSearchPath("."),
            ]
        ),
        .executableTarget(
            name: "SermonEdit",
            dependencies: ["CLame"],
            path: "Sources/SermonEdit"
        ),
        .testTarget(
            name: "SermonEditTests",
            dependencies: ["SermonEdit"],
            path: "Tests/SermonEditTests"
        ),
    ]
)
