// swift-tools-version: 5.9
import PackageDescription

// `scripts/check-swift.sh` makes the two libraries next to a copy of this.
let package = Package(
    name: "App",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../Demo"), .package(path: "../Second")],
    targets: [
        .executableTarget(
            name: "App",
            dependencies: [.product(name: "Demo", package: "Demo"), .product(name: "Second", package: "Second")])
    ])
