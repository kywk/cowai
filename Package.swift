// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Kawai",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "KawaiCore"),
        .target(name: "KawaiFocus"),
        .target(name: "KawaiSpaces"),
        .testTarget(name: "KawaiCoreTests", dependencies: ["KawaiCore"])
    ]
)
