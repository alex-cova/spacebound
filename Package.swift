// swift-tools-version: 6.0
import Foundation
import PackageDescription

// The LLVM that compiles Java modules, linked statically. Only building
// spacebound needs it, not running it.
let environment = ProcessInfo.processInfo.environment
let llvmPrefixes =
    environment["SPACEBOUND_LLVM_PREFIX"].map { [$0] }
    ?? ["/opt/homebrew/opt/llvm@22", "/usr/local/opt/llvm@22", "/usr/lib/llvm-22"]
guard
    let llvm = llvmPrefixes.first(where: {
        FileManager.default.fileExists(atPath: $0 + "/include/llvm/IR/Module.h")
    })
else {
    fatalError(
        "spacebound needs LLVM 22 to build: `brew install llvm@22`, or the llvm-22-dev package of "
            + "apt.llvm.org, or set SPACEBOUND_LLVM_PREFIX. Looked in \(llvmPrefixes.joined(separator: ", "))")
}

// In the order that `llvm-config --link-static --libs core irreader passes
// aarch64codegen aarch64asmparser aarch64desc aarch64info x86codegen
// x86asmparser x86desc x86info` gives them.
let llvmLibraries = [
    "X86AsmParser", "X86CodeGen", "X86Desc", "X86Info", "MCDisassembler", "AArch64AsmParser", "AArch64CodeGen",
    "AsmPrinter", "AArch64Desc", "AArch64Utils", "AArch64Info", "Passes", "IRPrinter", "HipStdPar", "Coroutines",
    "ipo", "Instrumentation", "Vectorize", "SandboxIR", "Linker", "FrontendOpenMP", "FrontendDirective",
    "FrontendAtomic", "FrontendOffloading", "ObjectYAML", "GlobalISel", "SelectionDAG", "CodeGen", "Target",
    "ScalarOpts", "InstCombine", "ObjCARCOpts", "CodeGenTypes", "CGData", "BitWriter", "CFGuard",
    "AggressiveInstCombine", "TransformUtils", "Analysis", "ProfileData", "Symbolize", "DebugInfoBTF",
    "DebugInfoPDB", "DebugInfoMSF", "DebugInfoCodeView", "DebugInfoGSYM", "DebugInfoDWARF", "Object", "TextAPI",
    "MCParser", "MC", "DebugInfoDWARFLowLevel", "FrontendHLSL", "IRReader", "BitReader", "AsmParser", "Core",
    "Remarks", "BitstreamReader", "BinaryFormat", "TargetParser", "Support", "Demangle",
].map { "-lLLVM" + $0 }

#if os(macOS)
// The archive, so that the compiler runs where Homebrew's zstd is not.
let zstdPrefixes =
    environment["SPACEBOUND_ZSTD_PREFIX"].map { [$0] } ?? ["/opt/homebrew/opt/zstd", "/usr/local/opt/zstd"]
let zstd = zstdPrefixes.map { $0 + "/lib/libzstd.a" }.filter { FileManager.default.fileExists(atPath: $0) }
let llvmSystemLibraries = Array(zstd.prefix(1)) + ["-lz"]
#else
let llvmSystemLibraries = ["-lzstd", "-lz"]
#endif

let package = Package(
    name: "spacebound",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "spacebound", targets: ["spacebound"])
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
        .package(url: "https://github.com/weichsel/ZIPFoundation", from: "0.9.19"),
    ],
    targets: [
        .target(
            name: "CLLVMBridge",
            cxxSettings: [
                .unsafeFlags(["-I\(llvm)/include", "-fno-exceptions", "-fno-rtti"]),
                // As the libraries are built, so that the templates of the headers that both have
                // are the same code in a debug build.
                .define("NDEBUG"),
                .define("__STDC_CONSTANT_MACROS"), .define("__STDC_FORMAT_MACROS"), .define("__STDC_LIMIT_MACROS"),
            ],
            linkerSettings: [.unsafeFlags(["-L\(llvm)/lib"] + llvmLibraries + llvmSystemLibraries)]
        ),
        // SHA-256 with the processor's instructions, where there is no CryptoKit.
        .target(name: "CSHA256"),
        .target(name: "Hashing", dependencies: ["CSHA256"]),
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
                "BuildSupport", "SpringSupport", "SwiftInterop", "CLLVMBridge", "CSystemZlib",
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
        .testTarget(name: "CacheTests", dependencies: ["Cache", "Hashing"]),
    ],
    cxxLanguageStandard: .cxx17
)
