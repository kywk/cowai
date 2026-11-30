// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "cowwai",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "cowwai", targets: ["CowwaiApp"])],
    targets: [
        .target(name: "CowwaiCore"),
        .target(name: "CowwaiFocus"),
        .target(name: "CowwaiSpaces"),
        .target(name: "CowwaiTiling"),
        .executableTarget(name: "CowwaiApp", dependencies: ["CowwaiCore", "CowwaiFocus", "CowwaiSpaces", "CowwaiTiling", "CowwaiRecovery"]),
        .target(name: "CowwaiRecovery"),
        .testTarget(name: "CowwaiRecoveryTests", dependencies: ["CowwaiRecovery"]),
        .testTarget(name: "CowwaiTilingTests", dependencies: ["CowwaiTiling"]),
        .testTarget(name: "CowwaiCoreTests", dependencies: ["CowwaiCore"]),
        .testTarget(name: "CowwaiAppTests", dependencies: ["CowwaiApp", "CowwaiCore", "CowwaiRecovery"])
    ]
)
