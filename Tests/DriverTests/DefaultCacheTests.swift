import Foundation
import SpaceboundTestSupport
import Testing

@testable import Driver

@Suite("Default cache")
struct DefaultCacheTests {
    @Test("SPACEBOUND_CACHE_DIR wins over the user's cache directory")
    func location() {
        #expect(defaultCacheDirectory(environment: ["SPACEBOUND_CACHE_DIR": "/c", "HOME": "/h"]) == "/c")
        let standard = defaultCacheDirectory(environment: ["SPACEBOUND_CACHE_DIR": "", "HOME": "/h"])
        #if os(macOS)
        #expect(standard == "/h/Library/Caches/spacebound")
        #else
        #expect(standard == "/h/.cache/spacebound")
        #expect(defaultCacheDirectory(environment: ["XDG_CACHE_HOME": "/x", "HOME": "/h"]) == "/x/spacebound")
        #endif
        #expect(cacheDirectory(explicit: "/c", disabled: true) == nil)
        #expect(cacheDirectory(explicit: "/c", disabled: false) == "/c")
    }

    @Test("Cleaning leaves files that are not from a build")
    func clean() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-clean-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(
            at: dir.appendingPathComponent("objects/ab"), withIntermediateDirectories: true)
        let other = dir.appendingPathComponent("notes.txt")
        try Data("mine".utf8).write(to: other)
        #expect(try cleanCache(dir.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["notes.txt"])
        #expect(try !cleanCache(dir.path))
        try FileManager.default.removeItem(at: other)
        #expect(try !cleanCache(dir.path))
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }

    @Test("The fingerprint covers inputs, options and the runtime")
    func fingerprints() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-fingerprint-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let classes = dir.appendingPathComponent("classes/a")
        let runtime = dir.appendingPathComponent("runtime")
        for directory in [classes, runtime] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let file = classes.appendingPathComponent("A.class")
        try Data([1]).write(to: file)
        try Data([1]).write(to: runtime.appendingPathComponent("r.c"))
        let toolchain = ToolchainReport(
            swiftVersion: "", clang: ResolvedClang(path: "/bin/sh", fromExplicitFlag: false),
            clangVersion: "1", targetTriple: "t")
        let request = BuildRequest(
            output: dir.appendingPathComponent("app").path, runtimeDir: runtime.path,
            inputs: [dir.appendingPathComponent("classes").path])
        func print(_ change: (inout BuildRequest) -> Void = { _ in }) -> String? {
            var changed = request
            change(&changed)
            return fingerprint(of: changed, toolchain: toolchain)
        }
        let first = try #require(print())
        #expect(print() == first)
        #expect(print { $0.verbose = true; $0.jobs = 7; $0.statsJson = "s" } == first)
        for change: (inout BuildRequest) -> Void in [
            { $0.output += "2" }, { $0.mainClass = "B" }, { $0.optimization = .speed }, { $0.reflection = .app },
            { $0.missingClasses = .runtime }, { $0.admits = ["x"] }, { $0.springClasses = true },
            { $0.defaultJDKAdmits = false }, { $0.jdkHome = "/j" }, { $0.inventory = .failFast },
        ] {
            #expect(print(change) != first)
        }
        #expect(print { $0.inputs = ["/does/not/exist"] } == nil)

        // The contents count, not the time of the file.
        try Data([2]).write(to: file)
        #expect(print() != first)
        try Data([1]).write(to: file)
        #expect(print() == first)
        let added = classes.appendingPathComponent("added.txt")
        try Data().write(to: added)
        #expect(print() != first)
        try FileManager.default.removeItem(at: added)
        try Data([2]).write(to: runtime.appendingPathComponent("r.c"))
        #expect(print() != first)
    }
}
