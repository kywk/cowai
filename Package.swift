// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Kawai",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "Kawai", targets: ["KawaiApp"])],
    targets: [
        .target(name: "KawaiCore"),
        .target(name: "KawaiFocus"),
        .target(name: "KawaiSpaces"),
        .target(name: "KawaiTiling"),
        .executableTarget(name: "KawaiApp", dependencies: ["KawaiCore", "KawaiFocus", "KawaiSpaces", "KawaiTiling", "KawaiRecovery"]),
        .target(name: "KawaiRecovery"),
        .testTarget(name: "KawaiRecoveryTests", dependencies: ["KawaiRecovery"]),
        .testTarget(name: "KawaiTilingTests", dependencies: ["KawaiTiling"]),
        .testTarget(name: "KawaiCoreTests", dependencies: ["KawaiCore"]),
        .testTarget(name: "KawaiAppTests", dependencies: ["KawaiApp", "KawaiCore", "KawaiRecovery"])
    ]
)
