// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "App",
    platforms: [.macOS(.v14)],
    // What `spacebound swift` made; see ../run.sh.
    dependencies: [.package(path: "../TextTools")],
    targets: [.executableTarget(name: "App", dependencies: ["TextTools"])])
