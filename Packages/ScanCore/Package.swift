// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ScanCore",
    platforms: [.iOS("26.0"), .macOS("15.0")],
    products: [.library(name: "ScanCore", targets: ["ScanCore"])],
    targets: [
        .target(name: "ScanCore"),
        .testTarget(name: "ScanCoreTests", dependencies: ["ScanCore"]),
    ]
)
