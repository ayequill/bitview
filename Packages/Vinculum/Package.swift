// swift-tools-version: 6.2
import PackageDescription

// Vinculum 1.5.0 (MIT, https://github.com/2389-research/Vinculum at 4c06aab),
// vendored without its bundled math fonts, whose licences are not MIT, BSD or
// Apache. Math is set in the system's STIX Two Math. The Linux backend and the
// view classes are left out.
let package = Package(
    name: "Vinculum",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "VinculumLayout", targets: ["VinculumLayout"]),
        .library(name: "VinculumRender", targets: ["VinculumRender"]),
    ],
    targets: [
        .target(name: "VinculumLayout"),
        .target(name: "VinculumRender", dependencies: ["VinculumLayout"]),
    ]
)
