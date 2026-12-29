// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "App",
    platforms: [.macOS(.v14), .iOS(.v16)],
    dependencies: [.package(path: "../Adv")],
    targets: [.executableTarget(name: "App", dependencies: [.product(name: "Adv", package: "Adv")])])
