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

    @Test("Drains more than a pipe buffer before the child exits")
    func capturesLargeOutput() throws {
        let started = Date()
        let output = try captureOutput("/bin/sh", ["-c", "head -c 1048576 /dev/zero"])
        #expect(output.utf8.count == 1048576)
        #expect(Date().timeIntervalSince(started) < 5)
    }

    @Test("A cached probe notices a compiler change behind an unchanged wrapper")
    func probeFollowsWrapperTarget() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-clang-wrapper-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let realClang = try Clang.resolve(explicitPath: nil).path
        let selected = directory.appendingPathComponent("selected")
        let newer = directory.appendingPathComponent("newer-clang")
        let wrapper = directory.appendingPathComponent("clang")
        try realClang.write(to: selected, atomically: true, encoding: .utf8)
        let newerScript = """
            #!/bin/sh
            if [ "$1" = "--version" ]; then
                echo "Apple clang version 99.0.0 (simulated)"
                exit 0
            fi
            exec '\(realClang)' "$@"
            """
        try newerScript.write(to: newer, atomically: true, encoding: .utf8)
        let wrapperScript = """
            #!/bin/sh
            exec "$(cat '\(selected.path)')" "$@"
            """
        try wrapperScript.write(to: wrapper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: newer.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapper.path)
        let cache = directory.appendingPathComponent("cache").path
        let first = try probeBuildToolchain(explicitClangPath: wrapper.path, cacheDir: cache)
        try newer.path.write(to: selected, atomically: true, encoding: .utf8)
        let second = try probeBuildToolchain(explicitClangPath: wrapper.path, cacheDir: cache)
        #expect(first.clangVersion != second.clangVersion)
        #expect(second.clangVersion.contains("99.0.0"))
        let builds = directory.appendingPathComponent("cache/builds")
        let names = try FileManager.default.contentsOfDirectory(atPath: builds.path)
            .filter { $0.hasPrefix("toolchain-") && $0.hasSuffix(".json") }
        let stored = try #require(names.first)
        let text = try String(contentsOf: builds.appendingPathComponent(stored), encoding: .utf8)
        #expect(text.contains("99.0.0"))
    }
}
