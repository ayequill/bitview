// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MDViewerKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "MDViewerKit", targets: ["MDViewerKit"]),
    ],
    targets: [
        .target(name: "MDViewerKit", resources: [.process("Themes/Resources")]),
        .testTarget(name: "MDViewerKitTests", dependencies: ["MDViewerKit"]),
    ]
)
