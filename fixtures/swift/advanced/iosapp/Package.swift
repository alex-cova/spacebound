// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "IOSApp",
    platforms: [.iOS(.v16), .macOS(.v14)],
    dependencies: [.package(path: "../AdvIOS")],
    targets: [.executableTarget(name: "App", dependencies: [.product(name: "AdvIOS", package: "AdvIOS")])])
