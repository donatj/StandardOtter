// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "StandardOtter",
    platforms: [.macOS("26.0")],
    products: [.executable(name: "StandardOtter", targets: ["StandardOtter"])],
    dependencies: [
        .package(url: "https://github.com/mchakravarty/CodeEditorView.git", exact: "0.16.1")
    ],
    targets: [
        .executableTarget(name: "StandardOtter", dependencies: [.product(name: "CodeEditorView", package: "CodeEditorView"), .product(name: "LanguageSupport", package: "CodeEditorView")]),
        .testTarget(name: "StandardOtterTests", dependencies: ["StandardOtter"])
    ]
)
