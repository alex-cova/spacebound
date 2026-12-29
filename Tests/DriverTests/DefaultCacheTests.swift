import Cache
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

    @Test("Cache location records whether --cache-dir, the environment, or the default supplied it")
    func locationSource() {
        let explicit = resolveCacheLocation(
            explicit: "/flag", environment: ["SPACEBOUND_CACHE_DIR": "/env", "HOME": "/h"])
        #expect(explicit == CacheLocation(path: "/flag", source: .argument))
        let environment = resolveCacheLocation(
            explicit: nil, environment: ["SPACEBOUND_CACHE_DIR": "/env", "HOME": "/h"])
        #expect(environment == CacheLocation(path: "/env", source: .environment))
        let platform = resolveCacheLocation(
            explicit: nil, environment: ["SPACEBOUND_CACHE_DIR": "", "HOME": "/h"])
        #expect(platform.path == defaultCacheDirectory(environment: ["HOME": "/h"]))
        #expect(platform.source == .platform)
    }

    @Test("Describing a cache is read-only and counts only compiler categories")
    func cacheDescription() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory
            .appendingPathComponent("spacebound-describe-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let cache = root.appendingPathComponent("cache")
        for category in CacheLayout.categories {
            try files.createDirectory(
                at: cache.appendingPathComponent(category), withIntermediateDirectories: true)
        }
        try files.createDirectory(
            at: cache.appendingPathComponent("objects/ab"), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 100).write(to: cache.appendingPathComponent("objects/ab/one.o"))
        try Data(repeating: 2, count: 50).write(to: cache.appendingPathComponent("objects/two.o"))
        try Data(repeating: 3, count: 25).write(to: cache.appendingPathComponent("links/link"))
        try Data(repeating: 4, count: 10).write(to: cache.appendingPathComponent("builds/build"))
        try Data(repeating: 5, count: 5).write(to: cache.appendingPathComponent("module-index/index"))
        try Data(repeating: 9, count: 3).write(to: cache.appendingPathComponent("reachability/summary"))
        let notes = root.appendingPathComponent("notes")
        try files.createDirectory(at: notes, withIntermediateDirectories: true)
        try Data(repeating: 6, count: 1000).write(to: notes.appendingPathComponent("keep.txt"))

        let report = describeCache(CacheLocation(path: cache.path, source: .argument))
        #expect(report.path == cache.path)
        #expect(report.source == .argument)
        #expect(report.exists && report.isDirectory && report.readable && report.writable)
        #expect(!report.creatable && report.usable)
        #expect(report.totalFiles == 6)
        #expect(report.totalBytes == 193)
        #expect(report.pruneLimitBytes == CacheLayout.pruneLimitBytes)
        let byName = Dictionary(uniqueKeysWithValues: report.categories.map { ($0.name, $0) })
        #expect(byName["objects"] == CacheCategoryReport(name: "objects", exists: true, files: 2, bytes: 150))
        #expect(byName["links"] == CacheCategoryReport(name: "links", exists: true, files: 1, bytes: 25))
        #expect(byName["builds"] == CacheCategoryReport(name: "builds", exists: true, files: 1, bytes: 10))
        #expect(
            byName["module-index"] == CacheCategoryReport(
                name: "module-index", exists: true, files: 1, bytes: 5))
        #expect(
            byName["reachability"] == CacheCategoryReport(
                name: "reachability", exists: true, files: 1, bytes: 3))

        // A missing cache is described without being created.
        let missing = root.appendingPathComponent("never/created")
        let absent = describeCache(CacheLocation(path: missing.path, source: .environment))
        #expect(!files.fileExists(atPath: missing.path))
        #expect(!absent.exists && !absent.readable && !absent.writable)
        #expect(absent.creatable && absent.usable)
        #expect(absent.totalFiles == 0 && absent.totalBytes == 0)
        #expect(absent.categories.allSatisfy { !$0.exists && $0.files == 0 && $0.bytes == 0 })

        // A path below a regular file cannot be created, and a file is not a directory.
        let blocker = root.appendingPathComponent("blocker")
        try Data("not a directory".utf8).write(to: blocker)
        let blocked = describeCache(
            CacheLocation(path: blocker.appendingPathComponent("cache").path, source: .argument))
        #expect(!blocked.exists && !blocked.creatable && !blocked.usable)
        let asFile = describeCache(CacheLocation(path: blocker.path, source: .argument))
        #expect(asFile.exists && !asFile.isDirectory && !asFile.usable)
    }

    @Test("Dry-run describes what clean would remove and real clean keeps unrelated files")
    func cleanAt() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory
            .appendingPathComponent("spacebound-clean-at-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let cache = root.appendingPathComponent("cache")
        try files.createDirectory(
            at: cache.appendingPathComponent("objects/ab"), withIntermediateDirectories: true)
        try files.createDirectory(
            at: cache.appendingPathComponent("links"), withIntermediateDirectories: true)
        try Data(repeating: 7, count: 64).write(to: cache.appendingPathComponent("objects/ab/one.o"))
        try Data(repeating: 8, count: 6).write(to: cache.appendingPathComponent("links/link.stamp"))
        try files.createDirectory(at: root.appendingPathComponent("notes"), withIntermediateDirectories: true)
        let keep = root.appendingPathComponent("notes/keep.txt")
        try Data("mine".utf8).write(to: keep)
        let location = CacheLocation(path: cache.path, source: .argument)

        let dryRun = try cleanCache(at: location, dryRun: true)
        #expect(dryRun.dryRun && dryRun.found && !dryRun.deleted)
        #expect(dryRun.files == 2 && dryRun.bytes == 70)
        #expect(files.fileExists(atPath: cache.appendingPathComponent("objects/ab/one.o").path))
        #expect(files.fileExists(atPath: keep.path))

        let cleaned = try cleanCache(at: location)
        #expect(!cleaned.dryRun && cleaned.found && cleaned.deleted)
        #expect(cleaned.files == 2 && cleaned.bytes == 70)
        #expect(!files.fileExists(atPath: cache.appendingPathComponent("objects").path))
        #expect(!files.fileExists(atPath: cache.appendingPathComponent("links").path))
        #expect(files.fileExists(atPath: keep.path))

        let again = try cleanCache(at: location)
        #expect(!again.found && !again.deleted && again.files == 0 && again.bytes == 0)

        // With nothing else in the cache, clean removes the directory too.
        let only = root.appendingPathComponent("only")
        try files.createDirectory(at: only.appendingPathComponent("objects/cd"), withIntermediateDirectories: true)
        try Data([1]).write(to: only.appendingPathComponent("objects/cd/a.o"))
        _ = try cleanCache(at: CacheLocation(path: only.path, source: .argument))
        #expect(!files.fileExists(atPath: only.path))

        #expect(throws: BuildError.self) { try cleanCache("   ") }
        #expect(throws: BuildError.self) { try cleanCache("/") }
    }

    @Test("A marked cache is cleaned, and its own files and the user's are kept")
    func clean() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-clean-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(
            at: dir.appendingPathComponent("objects/ab"), withIntermediateDirectories: true)
        #expect(CacheMarker.adopt(dir.path))
        // Put there after it became a cache.
        let other = dir.appendingPathComponent("notes.txt")
        try Data("mine".utf8).write(to: other)
        #expect(try cleanCache(dir.path))
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
                == [CacheMarker.fileName, "notes.txt"])
        #expect(try !cleanCache(dir.path))
        try FileManager.default.removeItem(at: other)
        #expect(try !cleanCache(dir.path))
        #expect(FileManager.default.fileExists(atPath: dir.path))
    }

    @Test("A directory that is not a cache is not cleaned, unless forced")
    func cleanRefusesOtherDirectories() throws {
        let files = FileManager.default
        let dir = files.temporaryDirectory.appendingPathComponent("spacebound-not-cache-\(UUID().uuidString)")
        defer { try? files.removeItem(at: dir) }
        for path in ["builds", "objects", "src"] {
            try files.createDirectory(at: dir.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        let kept = ["builds/release.sh", "objects/notes.txt", "src/main.c"]
        for path in kept { try Data("precious".utf8).write(to: dir.appendingPathComponent(path)) }
        let location = CacheLocation(path: dir.path, source: .argument)
        #expect(throws: BuildError.self) { try cleanCache(at: location, dryRun: true) }
        #expect(throws: BuildError.self) { try cleanCache(at: location) }
        #expect(throws: BuildError.self) { try cleanCache(dir.path) }
        for path in kept { #expect(files.fileExists(atPath: dir.appendingPathComponent(path).path)) }
        #expect(!files.fileExists(atPath: dir.appendingPathComponent(CacheMarker.fileName).path))
        #expect(!describeCache(location).marked)
        // The user says that it is one.
        #expect(try cleanCache(at: location, force: true).deleted)
        #expect(try files.contentsOfDirectory(atPath: dir.path) == ["src"])
    }

    @Test("A cache from before the marker is cleaned, and a dry run writes nothing")
    func cleanUnmarkedCache() throws {
        let files = FileManager.default
        let dir = files.temporaryDirectory.appendingPathComponent("spacebound-old-cache-\(UUID().uuidString)")
        defer { try? files.removeItem(at: dir) }
        try files.createDirectory(at: dir.appendingPathComponent("objects/ab"), withIntermediateDirectories: true)
        try files.createDirectory(at: dir.appendingPathComponent("module-index/v2"), withIntermediateDirectories: true)
        try Data([1]).write(to: dir.appendingPathComponent("objects/ab/one.o"))
        let location = CacheLocation(path: dir.path, source: .argument)
        #expect(try cleanCache(at: location, dryRun: true).found)
        #expect(!files.fileExists(atPath: dir.appendingPathComponent(CacheMarker.fileName).path))
        #expect(try cleanCache(at: location).deleted)
        #expect(!files.fileExists(atPath: dir.path))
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
