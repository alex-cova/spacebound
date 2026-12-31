// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LibApp",
    platforms: [.macOS("26.0")],
    dependencies: [.package(path: "../AdvSmallPack")],
    targets: [.executableTarget(name: "LibApp", dependencies: [.product(name: "AdvSmallPack", package: "AdvSmallPack")])])
