// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LodeRunner",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "LodeRunner",
            path: "Sources/LodeRunner"
        )
    ]
)