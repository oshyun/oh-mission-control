// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "oh-mission-control",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        .executableTarget(
            name: "oh-mission-control",
            path: "Sources/oh-mission-control"
        )
    ]
)
