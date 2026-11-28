// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "cowai",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "cowai", targets: ["CowaiApp"])],
    targets: [
        .target(name: "CowaiCore"),
        .target(name: "CowaiFocus"),
        .target(name: "CowaiSpaces"),
        .target(name: "CowaiTiling"),
        .executableTarget(name: "CowaiApp", dependencies: ["CowaiCore", "CowaiFocus", "CowaiSpaces", "CowaiTiling", "CowaiRecovery"]),
        .target(name: "CowaiRecovery"),
        .testTarget(name: "CowaiRecoveryTests", dependencies: ["CowaiRecovery"]),
        .testTarget(name: "CowaiTilingTests", dependencies: ["CowaiTiling"]),
        .testTarget(name: "CowaiCoreTests", dependencies: ["CowaiCore"]),
        .testTarget(name: "CowaiAppTests", dependencies: ["CowaiApp", "CowaiCore", "CowaiRecovery"])
    ]
)
