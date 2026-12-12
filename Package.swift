// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Journal",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Journal", path: "Sources/Journal")
    ]
)
