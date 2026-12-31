// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "App",
    platforms: [.macOS("26.0")],
    // What `spacebound swift` made; see ../run.sh.
    dependencies: [.package(path: "../TextTools")],
    targets: [.executableTarget(name: "App", dependencies: ["TextTools"])])
