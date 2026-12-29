import Driver
import Foundation
import Testing

private struct CLIResult {
    var status: Int32
    var stdout: String
    var stderr: String
}

private func cliBinary() -> URL {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let executable = FileManager.default.isExecutableFile
    // Prefer the binary beside the test executable, including under a
    // target-triple build directory. Then fall back to the stable symlinks.
    let testPath = CommandLine.arguments.first ?? ""
    for marker in ["/debug/", "/release/"] {
        if let range = testPath.range(of: marker) {
            let directory = String(testPath[..<range.lowerBound]) + String(marker.dropLast())
            let candidate = URL(fileURLWithPath: directory).appendingPathComponent("spacebound")
            if executable(candidate.path) { return candidate }
        }
    }
    let configuration = testPath.contains("/release/") ? "release" : "debug"
    let preferred = root.appendingPathComponent(".build/\(configuration)/spacebound")
    if executable(preferred.path) { return preferred }
    for name in ["debug", "release"] {
        let candidate = root.appendingPathComponent(".build/\(name)/spacebound")
        if executable(candidate.path) { return candidate }
    }
    return preferred
}

private func runCLI(
    _ arguments: [String], environment: [String: String] = [:],
    removing removed: [String] = ["SPACEBOUND_CACHE_DIR"]
) throws -> CLIResult {
    let process = Process()
    process.executableURL = cliBinary()
    process.arguments = arguments
    var childEnvironment = ProcessInfo.processInfo.environment
    for key in removed { childEnvironment.removeValue(forKey: key) }
    for (key, value) in environment { childEnvironment[key] = value }
    process.environment = childEnvironment
    let out = Pipe()
    let err = Pipe()
    process.standardOutput = out
    process.standardError = err
    try process.run()
    process.waitUntilExit()
    return CLIResult(
        status: process.terminationStatus,
        stdout: String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
        stderr: String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
}

private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("spacebound-cli-cache-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    try body(directory)
}

private func write(_ bytes: [UInt8], to url: URL) throws {
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(bytes).write(to: url)
}

@Suite("CLI cache commands")
struct CacheCommandTests {
    @Test("describe --json reports the cache and never creates a missing one")
    func describeJSON() throws {
        try withTemporaryDirectory { root in
            let cache = root.appendingPathComponent("cache")
            try write(Array(repeating: 1, count: 100), to: cache.appendingPathComponent("objects/ab/one.o"))
            try write(Array(repeating: 2, count: 20), to: cache.appendingPathComponent("links/link"))
            let note = root.appendingPathComponent("note.txt")
            try write(Array(repeating: 3, count: 500), to: note)

            let result = try runCLI(["cache", "describe", "--cache-dir", cache.path, "--json"])
            #expect(result.status == 0)
            #expect(result.stderr.isEmpty)
            let report = try JSONDecoder().decode(CacheReport.self, from: Data(result.stdout.utf8))
            #expect(report.path == cache.path)
            #expect(report.source == .argument)
            #expect(report.exists && report.isDirectory && report.readable && report.writable)
            #expect(report.usable && !report.creatable)
            #expect(report.totalFiles == 2 && report.totalBytes == 120)
            #expect(report.pruneLimitBytes == CacheLayout.pruneLimitBytes)
            let categories = Dictionary(uniqueKeysWithValues: report.categories.map { ($0.name, $0) })
            #expect(categories["objects"] == CacheCategoryReport(name: "objects", exists: true, files: 1, bytes: 100))
            #expect(categories["links"] == CacheCategoryReport(name: "links", exists: true, files: 1, bytes: 20))
            #expect(categories["builds"] == CacheCategoryReport(name: "builds", exists: false, files: 0, bytes: 0))

            // Without a subcommand, cache uses describe and accepts its options.
            let bare = try runCLI(["cache", "--cache-dir", cache.path, "--json"])
            #expect(bare.status == 0)
            #expect(bare.stderr.isEmpty)
            #expect(try JSONDecoder().decode(CacheReport.self, from: Data(bare.stdout.utf8)) == report)

            let missing = root.appendingPathComponent("missing/nested/cache")
            let absent = try runCLI(["cache", "describe", "--cache-dir", missing.path, "--json"])
            #expect(absent.status == 0)
            #expect(!FileManager.default.fileExists(atPath: missing.path))
            let absentReport = try JSONDecoder().decode(CacheReport.self, from: Data(absent.stdout.utf8))
            #expect(!absentReport.exists && !absentReport.readable && !absentReport.writable)
            #expect(absentReport.creatable && absentReport.usable)
            #expect(absentReport.totalFiles == 0 && absentReport.totalBytes == 0)
        }
    }

    @Test("cache describe reports SPACEBOUND_CACHE_DIR as the source")
    func environmentSource() throws {
        try withTemporaryDirectory { root in
            let cache = root.appendingPathComponent("from-env")
            try write([1, 2, 3], to: cache.appendingPathComponent("builds/record.json"))
            let result = try runCLI(
                ["cache", "describe", "--json"], environment: ["SPACEBOUND_CACHE_DIR": cache.path])
            #expect(result.status == 0)
            #expect(result.stderr.isEmpty)
            let report = try JSONDecoder().decode(CacheReport.self, from: Data(result.stdout.utf8))
            #expect(report.path == cache.path)
            #expect(report.source == .environment)
            #expect(report.totalFiles == 1 && report.totalBytes == 3)
        }
    }

    @Test("bare cache prints a human-readable summary")
    func humanDescription() throws {
        try withTemporaryDirectory { root in
            let cache = root.appendingPathComponent("cache")
            try write([1, 2, 3, 4, 5], to: cache.appendingPathComponent("objects/ab/one.o"))
            let result = try runCLI(["cache", "--cache-dir", cache.path])
            #expect(result.status == 0)
            #expect(result.stderr.isEmpty)
            #expect(result.stdout.contains("Cache: \(cache.path)\n"))
            #expect(result.stdout.contains("Source: --cache-dir\n"))
            #expect(result.stdout.contains("State: ready\n"))
            #expect(result.stdout.contains("Size: 5 B in 1 file\n"))
            #expect(result.stdout.contains("Prune limit: 5.0 GiB\n"))
            #expect(result.stdout.contains("objects      1 file, 5 B\n"))
            #expect(result.stdout.contains("links        0 files, 0 B (not present)\n"))
        }
    }

    @Test("cache clean supports dry-run, JSON and preserves unrelated files")
    func clean() throws {
        try withTemporaryDirectory { root in
            let cache = root.appendingPathComponent("cache")
            let object = cache.appendingPathComponent("objects/ab/one.o")
            let link = cache.appendingPathComponent("links/link")
            let keep = cache.appendingPathComponent("my-library.a")
            try write([1, 2, 3, 4, 5], to: object)
            try write([6, 7], to: link)
            // A build marked the cache; the library was put there later.
            try write(Array("Signature: 8a477f597d28d172789f06886806bc55\n".utf8), to: cache.appendingPathComponent("CACHEDIR.TAG"))
            try write([9], to: keep)

            let dryRun = try runCLI(["cache", "clean", "--cache-dir", cache.path, "--dry-run"])
            #expect(dryRun.status == 0)
            #expect(dryRun.stderr.isEmpty)
            #expect(
                dryRun.stdout
                    == "spacebound: would remove 2 files, 7 B from \(cache.path):\n  objects/  1 file, 5 B\n  links/  1 file, 2 B\n")
            #expect(FileManager.default.fileExists(atPath: object.path))
            #expect(FileManager.default.fileExists(atPath: link.path))

            let cleaned = try runCLI(["cache", "clean", "--cache-dir", cache.path, "--json"])
            #expect(cleaned.status == 0)
            #expect(cleaned.stderr.isEmpty)
            let result = try JSONDecoder().decode(CacheCleanResult.self, from: Data(cleaned.stdout.utf8))
            #expect(result.path == cache.path)
            #expect(result.source == .argument)
            #expect(!result.dryRun && result.found && result.deleted)
            #expect(result.files == 2 && result.bytes == 7)
            #expect(!FileManager.default.fileExists(atPath: cache.appendingPathComponent("objects").path))
            #expect(!FileManager.default.fileExists(atPath: cache.appendingPathComponent("links").path))
            #expect(FileManager.default.fileExists(atPath: keep.path))

            let again = try runCLI(["cache", "clean", "--cache-dir", cache.path])
            #expect(again.status == 0)
            #expect(again.stdout == "spacebound: nothing to clean at \(cache.path)\n")
            #expect(again.stderr.isEmpty)
        }
    }

    @Test("cache clean refuses a directory with other files and no marker, unless forced")
    func cleanRefusesOtherDirectories() throws {
        try withTemporaryDirectory { root in
            let project = root.appendingPathComponent("project")
            let script = project.appendingPathComponent("builds/release.sh")
            let notes = project.appendingPathComponent("objects/notes.txt")
            let source = project.appendingPathComponent("src/main.c")
            for file in [script, notes, source] { try write(Array("precious".utf8), to: file) }
            let pack = project.appendingPathComponent("packs/web/manifest.json")
            try write(Array("{}".utf8), to: pack)
            for arguments in [["cache", "clean", "--dry-run"], ["cache", "clean"], ["clean"], ["pack", "clean"]] {
                let refused = try runCLI(arguments + ["--cache-dir", project.path])
                #expect(refused.status != 0, "\(arguments)")
                #expect(refused.stderr.contains("CACHEDIR.TAG"), "\(arguments): \(refused.stderr)")
            }
            for file in [script, notes, source, pack] { #expect(FileManager.default.fileExists(atPath: file.path)) }
            let forced = try runCLI(["cache", "clean", "--cache-dir", project.path, "--force"])
            #expect(forced.status == 0)
            #expect(!FileManager.default.fileExists(atPath: script.path))
            #expect(FileManager.default.fileExists(atPath: source.path))
        }
    }

    @Test("spacebound clean keeps its existing messages")
    func legacyClean() throws {
        try withTemporaryDirectory { root in
            let cache = root.appendingPathComponent("cache")
            try write([1], to: cache.appendingPathComponent("module-index/entry"))
            let first = try runCLI(["clean", "--cache-dir", cache.path])
            #expect(first.status == 0)
            #expect(first.stdout == "spacebound: cleaned \(cache.path)\n")
            #expect(first.stderr.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: cache.path))
            let second = try runCLI(["clean", "--cache-dir", cache.path])
            #expect(second.status == 0)
            #expect(second.stdout == "spacebound: nothing to clean at \(cache.path)\n")
        }
    }

    @Test("an empty --cache-dir is a usage error with the subcommand's own usage")
    func emptyCacheDirectory() throws {
        let describe = try runCLI(["cache", "describe", "--cache-dir", ""])
        #expect(describe.status == 2)
        #expect(describe.stdout.isEmpty)
        #expect(describe.stderr.contains("--cache-dir must not be empty"))
        #expect(describe.stderr.contains("Usage: spacebound cache describe"))
        #expect(!describe.stderr.contains("Usage: spacebound <subcommand>"))

        let clean = try runCLI(["cache", "clean", "--cache-dir", "   "])
        #expect(clean.status == 2)
        #expect(clean.stderr.contains("--cache-dir must not be empty"))
        #expect(clean.stderr.contains("Usage: spacebound cache clean"))

        let legacy = try runCLI(["clean", "--cache-dir", ""])
        #expect(legacy.status == 2)
        #expect(legacy.stderr.contains("Usage: spacebound clean"))
    }
}
