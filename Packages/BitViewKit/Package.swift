// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "BitViewKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "BitViewKit", targets: ["BitViewKit"]),
    ],
    targets: [
        .target(name: "BitViewKit", resources: [.process("Themes/Resources")]),
        .testTarget(name: "BitViewKitTests", dependencies: ["BitViewKit"]),
    ]
)
