import Foundation
import Testing

@testable import Driver

@Suite("Clang discovery")
struct ClangDiscoveryTests {
    @Test("Resolves clang from PATH by default")
    func resolvesFromPath() throws {
        let clang = try Clang.resolve(explicitPath: nil)
        #expect(!clang.fromExplicitFlag)
        #expect(clang.path.hasSuffix("clang"))
    }

    @Test("Honors an explicit path")
    func honorsExplicitPath() throws {
        let found = try Clang.resolve(explicitPath: nil)
        let clang = try Clang.resolve(explicitPath: found.path)
        #expect(clang.fromExplicitFlag)
        #expect(clang.path == found.path)
    }

    @Test("Rejects a missing explicit path")
    func rejectsMissingPath() {
        #expect(throws: ClangError.self) {
            try Clang.resolve(explicitPath: "/nonexistent/clang-xyz")
        }
    }

    @Test("Passes thousands of arguments, also ones with spaces, quotes and backslashes")
    func passesManyArguments() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("many \\ \" arguments $x")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("a.c")
        let object = directory.appendingPathComponent("a.o")
        try "int last = N4999;".write(to: source, atomically: true, encoding: .utf8)
        let clang = try Clang.resolve(explicitPath: nil)
        try runClang(
            clang.path, args: (0 ..< 5000).map { "-DN\($0)=\($0)" } + ["-c", source.path, "-o", object.path])
        #expect(FileManager.default.fileExists(atPath: object.path))
    }

    @Test("Probes version and target triple")
    func probesVersionAndTriple() throws {
        let report = try probeToolchain(explicitClangPath: nil)
        #expect(!report.swiftVersion.isEmpty)
        #expect(!report.clangVersion.isEmpty)
        #expect(!report.targetTriple.isEmpty)
        #expect(report.spaceboundVersion == Toolchain.version)
        #expect(report.runtimeABIVersion == Toolchain.runtimeABIVersion)
    }
}
