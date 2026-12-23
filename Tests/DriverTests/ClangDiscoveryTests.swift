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
