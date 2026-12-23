// swift-tools-version: 6.2
import PackageDescription

// MermaidKit 2.13.0 (MIT, https://github.com/2389-research/MermaidKit at
// d1e6de6d), vendored so diagrams can be drawn with the app's own colours and
// line widths. The Linux backend, the C bridge and the command line tools are
// left out.
let package = Package(
    name: "MermaidKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "MermaidLayout", targets: ["MermaidLayout"]),
        .library(name: "MermaidRender", targets: ["MermaidRender"]),
    ],
    targets: [
        .target(name: "MermaidLayout"),
        .target(name: "MermaidRender", dependencies: ["MermaidLayout"]),
    ]
)
