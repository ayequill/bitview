// swift-tools-version: 6.2
import PackageDescription

// Vendored from https://github.com/2389-research/Quoin — see VENDORED.md.
let package = Package(
    name: "Quoin",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "QuoinCore", targets: ["QuoinCore"]),
        .library(name: "QuoinRender", targets: ["QuoinRender"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.9.0"),
        // The parser swift-markdown wraps, pinned here.
        .package(url: "https://github.com/swiftlang/swift-cmark.git", exact: "0.9.0"),
        // MermaidKit, vendored to patch its diagram colours.
        .package(path: "../MermaidKit"),
        // Vinculum 1.5.0 without its bundled fonts.
        .package(path: "../Vinculum"),
        .package(path: "../BitViewKit"),
    ],
    targets: [
        .target(
            name: "QuoinCore",
            dependencies: [
                .product(name: "Markdown", package: "swift-markdown"),
                // The parser inside it, to measure nesting before it converts.
                .product(name: "cmark-gfm", package: "swift-cmark"),
                .product(name: "cmark-gfm-extensions", package: "swift-cmark"),
                .product(name: "MermaidLayout", package: "MermaidKit"),
                .product(name: "VinculumLayout", package: "Vinculum"),
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "QuoinRender",
            dependencies: [
                "QuoinCore",
                .product(name: "MermaidLayout", package: "MermaidKit"),
                .product(name: "MermaidRender", package: "MermaidKit"),
                .product(name: "VinculumRender", package: "Vinculum"),
                .product(name: "BitViewKit", package: "BitViewKit"),
            ],
            // Upstream's Swift 5 mode: the caret and viewport code is not
            // yet clean under Swift 6 checking.
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "QuoinCoreTests",
            // The round-trip tests read and write through the app's own file type.
            dependencies: ["QuoinCore", .product(name: "BitViewKit", package: "BitViewKit")]
        ),
        .testTarget(
            name: "QuoinRenderTests",
            dependencies: [
                "QuoinRender", "QuoinCore", .product(name: "BitViewKit", package: "BitViewKit"),
                // The hostile inputs are made from the formula parser's tables.
                .product(name: "VinculumLayout", package: "Vinculum"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
