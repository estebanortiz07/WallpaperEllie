// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Lienzo",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Lienzo",
            path: "Sources/Lienzo"
        )
    ]
)
