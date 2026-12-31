// swift-tools-version: 5.9
import PackageDescription

// `scripts/check-swift.sh` makes the libraries next to a copy of this.
let package = Package(
    name: "App",
    platforms: [.macOS("26.0")],
    dependencies: [.package(path: "../Demo"), .package(path: "../Second"), .package(path: "../ShapeKit")],
    targets: [
        .executableTarget(
            name: "App",
            dependencies: [.product(name: "Demo", package: "Demo"), .product(name: "Second", package: "Second")]),
        .executableTarget(name: "Objects", dependencies: [.product(name: "ShapeKit", package: "ShapeKit")]),
    ])
