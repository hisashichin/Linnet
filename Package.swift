// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "NatureAtlasStudio",
    platforms: [.macOS(.v26)],
    products: [.library(name: "NatureAtlasCore", targets: ["NatureAtlasCore"])],
    targets: [
        .systemLibrary(name: "CSQLite", pkgConfig: nil),
        .target(name: "NatureAtlasCore", dependencies: ["CSQLite"]),
        .testTarget(name: "NatureAtlasCoreTests", dependencies: ["NatureAtlasCore"])
    ]
)
