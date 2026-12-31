// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "spacebound",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "spacebound", targets: ["spacebound"])
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
        .package(url: "https://github.com/weichsel/ZIPFoundation", from: "0.9.19"),
    ],
    targets: [
        .target(name: "Hashing"),
        // zlib of the system, for compressed resources of a JDK runtime image.
        .systemLibrary(name: "CSystemZlib"),
        .target(
            name: "ClassFile",
            dependencies: [
                "CSystemZlib",
                "Hashing",
                "Library",
                .product(name: "ZIPFoundation", package: "ZIPFoundation")
            ]
        ),
        .target(name: "Analysis", dependencies: ["ClassFile", "Cache"]),
        .target(name: "Optimizer", dependencies: ["ClassFile", "Analysis"]),
        .target(name: "Codegen", dependencies: ["Cache", "ClassFile", "Analysis", "Optimizer"]),
        .target(name: "Cache", dependencies: ["Hashing"]),
        .target(name: "BuildSupport", dependencies: ["Analysis", "ClassFile", "Hashing"]),
        .target(name: "SpringSupport", dependencies: ["Analysis", "ClassFile", "BuildSupport"]),
        .target(name: "SwiftInterop", dependencies: ["Analysis", "ClassFile", "BuildSupport"]),
        .target(
            name: "Driver",
            dependencies: [
                "BuildSupport", "SpringSupport", "SwiftInterop",
                "Cache", "ClassFile", "Analysis", "Codegen", "Optimizer"
            ]
        ),
        .target(name: "Library"),
        .executableTarget(
            name: "spacebound",
            dependencies: [
                "ClassFile",
                "Analysis",
                "Codegen",
                "Cache",
                "Driver",
                "BuildSupport",
                "Library",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            resources: [.copy("../../runtime")]
        ),
        .target(
            name: "SpaceboundTestSupport",
            dependencies: ["ClassFile"],
            path: "Tests/SpaceboundTestSupport"
        ),
        .testTarget(
            name: "DriverTests",
            dependencies: ["Cache", "Driver", "SpaceboundTestSupport", "spacebound"]),
        .testTarget(
            name: "CLITests",
            dependencies: ["Driver", "SpaceboundTestSupport", "spacebound"]),
        .testTarget(name: "ClassFileTests", dependencies: ["CSystemZlib", "ClassFile"]),
        .testTarget(
            name: "AnalysisTests", dependencies: ["Analysis", "ClassFile", "SpaceboundTestSupport"]),
        .testTarget(name: "CodegenTests", dependencies: ["Codegen", "ClassFile"]),
        .testTarget(
            name: "OptimizerTests",
            dependencies: ["Optimizer", "Analysis", "ClassFile", "SpaceboundTestSupport"]),
        .testTarget(name: "CacheTests", dependencies: ["Cache"]),
    ]
)
