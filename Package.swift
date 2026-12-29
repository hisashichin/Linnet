// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Linnet",
    platforms: [.macOS(.v26)],
    products: [.library(name: "LinnetCore", targets: ["LinnetCore"])],
    targets: [
        .systemLibrary(name: "CSQLite", pkgConfig: nil),
        .target(name: "LinnetCore", dependencies: ["CSQLite"]),
        .testTarget(name: "LinnetCoreTests", dependencies: ["LinnetCore"])
    ]
)
