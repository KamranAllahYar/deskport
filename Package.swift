// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Deskport",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Deskport",
            path: "Sources/Deskport"
        )
    ]
)
