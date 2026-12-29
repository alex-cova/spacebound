import ArgumentParser
import Driver
import Foundation

/// `spacebound cache` without a subcommand describes the cache.
struct CacheCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "cache",
        abstract: "Inspect or clean cached compilation artifacts.",
        usage: "spacebound cache [--cache-dir <dir>] [--json]\nspacebound cache clean [--cache-dir <dir>] [--dry-run] [--force] [--json]",
        discussion: """
            The cache holds compiled objects, link and build records, the module index,
            reachability summaries, and dependency packs. Precompiled libraries written
            directly by `spacebound lib` (.a and .sbmeta) are explicit outputs and are not
            cache entries.
            A cache is marked by a CACHEDIR.TAG file. Clean removes nothing from a
            directory without it that holds other files too, unless --force is given.
            Running this command without a subcommand describes the cache.
            """,
        subcommands: [CacheDescribe.self, CacheClean.self],
        defaultSubcommand: CacheDescribe.self)
}

struct CacheDescribe: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "describe",
        abstract: "Describe the compilation cache (default when no subcommand is given).")

    @Option(
        name: .customLong("cache-dir"),
        help: "Cache directory to inspect (default: SPACEBOUND_CACHE_DIR, or the user's cache directory).")
    var cacheDir: String?
    @Flag(name: .customLong("json"), help: "Print the report as JSON.")
    var json: Bool = false

    func validate() throws {
        _ = try validatedCacheDirectory(cacheDir)
    }

    func run() throws {
        let report = describeCache(resolveCacheLocation(explicit: cacheDir))
        if json {
            try printCacheJSON(report)
        } else {
            printCacheDescription(report)
        }
    }
}

struct CacheClean: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "clean",
        abstract: "Remove cached compilation artifacts.")

    @Option(
        name: .customLong("cache-dir"),
        help: "Cache directory to clean (default: SPACEBOUND_CACHE_DIR, or the user's cache directory).")
    var cacheDir: String?
    @Flag(name: .customLong("dry-run"), help: "Show what would be removed without deleting anything.")
    var dryRun: Bool = false
    @Flag(
        name: .customLong("force"),
        help: "Clean a directory without the cache marker (CACHEDIR.TAG) that holds other files too.")
    var force: Bool = false
    @Flag(name: .customLong("json"), help: "Print the result as JSON.")
    var json: Bool = false

    func validate() throws {
        _ = try validatedCacheDirectory(cacheDir)
    }

    func run() throws {
        let location = resolveCacheLocation(explicit: cacheDir)
        let result = try cleanCache(at: location, dryRun: dryRun, force: force)
        if json {
            try printCacheJSON(result)
        } else {
            printCacheCleanResult(result)
        }
    }
}

func validatedCacheDirectory(_ raw: String?) throws -> String? {
    if let raw, raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        throw ValidationError("--cache-dir must not be empty")
    }
    return raw
}

private func printCacheJSON<T: Encodable>(_ value: T) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let text = String(decoding: try encoder.encode(value), as: UTF8.self)
    print(text)
}

private func printCacheDescription(_ report: CacheReport) {
    print("Cache: \(report.path)")
    print("Source: \(cacheSourceDescription(report.source))")
    print("State: \(cacheStateDescription(report))")
    if report.exists {
        print("Marker: \(report.marked ? "CACHEDIR.TAG" : "none; a build adds CACHEDIR.TAG unless other files are here")")
    }
    print("Size: \(formatByteCount(report.totalBytes)) in \(fileCount(report.totalFiles))")
    print("Prune limit: \(formatByteCount(report.pruneLimitBytes))")
    for category in report.categories {
        let name = category.name.padding(toLength: 12, withPad: " ", startingAt: 0)
        let presence = category.exists ? "" : " (not present)"
        print("  \(name) \(fileCount(category.files)), \(formatByteCount(category.bytes))\(presence)")
    }
}

private func printCacheCleanResult(_ result: CacheCleanResult) {
    guard result.found else {
        print("spacebound: nothing to clean at \(result.path)")
        return
    }
    let amount = "\(fileCount(result.files)), \(formatByteCount(result.bytes))"
    if result.dryRun {
        print("spacebound: would remove \(amount) from \(result.path):")
    } else {
        print("spacebound: cleaned \(result.path) (\(amount)):")
    }
    for category in result.categories where category.exists {
        print("  \(category.name)/  \(fileCount(category.files)), \(formatByteCount(category.bytes))")
    }
}

private func cacheSourceDescription(_ source: CacheLocationSource) -> String {
    switch source {
    case .argument: "--cache-dir"
    case .environment: "SPACEBOUND_CACHE_DIR"
    case .platform: "default"
    }
}

private func cacheStateDescription(_ report: CacheReport) -> String {
    if report.usable {
        return report.exists ? "ready" : "not created; ready"
    }
    if report.exists && !report.isDirectory { return "not usable (not a directory)" }
    if report.exists && !report.readable { return "not usable (not readable)" }
    if report.exists && !report.writable { return "not usable (not writable)" }
    return "not usable (cannot create directory)"
}

private func fileCount(_ files: Int) -> String {
    "\(files) \(files == 1 ? "file" : "files")"
}

private func formatByteCount(_ bytes: Int64) -> String {
    guard bytes >= 1024 else { return "\(bytes) B" }
    let units = ["KiB", "MiB", "GiB", "TiB"]
    var value = Double(bytes)
    var unit = -1
    while value >= 1024, unit < units.count - 1 {
        value /= 1024
        unit += 1
    }
    return String(format: "%.1f", value) + " " + units[unit]
}
