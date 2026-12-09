// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Pane",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "Pane", targets: ["Pane"])],
    targets: [
        .executableTarget(name: "Pane"),
        .testTarget(name: "PaneTests", dependencies: ["Pane"])
    ]
)
