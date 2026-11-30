// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "NextCap",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "NextCap",
            path: "Sources/NextCap"
        ),
    ]
)
