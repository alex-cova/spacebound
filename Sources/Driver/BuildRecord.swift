import Codegen
import Cache
import Foundation
import BuildSupport

/// What a finished build leaves in the cache directory, so that the next one
/// can tell that there is nothing to do.
struct BuildRecord: Codable {
    /// `fingerprint(of:toolchain:)` of the build.
    var fingerprint: String
    /// `fileIdentity` of the executable.
    var output: String
    /// Warnings to repeat.
    var warnings: [String]
    /// The `--stats-json` of the build.
    var stats: Data

    static func url(cacheDir: String, output: String) -> URL {
        URL(fileURLWithPath: cacheDir, isDirectory: true)
            .appendingPathComponent("builds", isDirectory: true)
            .appendingPathComponent(SHA256.hex(canonicalOutputPath(output)) + ".json")
    }

    static func load(_ url: URL) -> BuildRecord? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(BuildRecord.self, from: $0) }
    }

    func save(_ url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    /// The stats for a build that found everything up to date.
    func repeatedStats(seconds: Double, toolchainSeconds: Double = 0, fingerprintSeconds: Double = 0) throws -> Data {
        guard var stats = try JSONSerialization.jsonObject(with: stats) as? [String: Any],
            var cache = stats["cache"] as? [String: Any], let phases = stats["seconds"] as? [String: Any]
        else { throw BuildError.io("cannot read the stats of the last build") }
        cache["hits"] = (cache["hits"] as? Int ?? 0) + (cache["misses"] as? Int ?? 0)
        cache["misses"] = 0
        stats["cache"] = cache
        let moduleCount = (stats["modules_reused"] as? Int ?? 0) + (stats["modules_regenerated"] as? Int ?? 0)
        if var layers = stats["cache_layers"] as? [String: Any] {
            layers["build_record"] = ["hit": true]
            layers["module_index"] = ["skipped": true]
            layers["object"] = ["skipped": true]
            layers["runtime"] = ["skipped": true]
            layers["reachability"] = ["skipped": true]
            layers["link"] = ["skipped": true]
            stats["cache_layers"] = layers
        }
        stats["modules_reused"] = moduleCount
        stats["modules_regenerated"] = 0
        stats["changed_modules"] = [String]()
        stats["objects_compiled"] = 0
        stats["runtime_unit_seconds"] = [String: Double]()
        stats["module_miss_reasons"] = [String: Int]()
        stats["module_miss_facts"] = [String: String]()
        stats["module_layers"] = [String: [String: Int]]()
        stats["module_cache_context_changes"] = [String]()
        stats["clang_invocations"] = 0
        stats["backend_pipeline_enabled"] = false
        stats["ir_modules"] = 0
        stats["clang_processes"] = 0
        stats["backend_compile_sum_seconds"] = 0.0
        stats["llvm_parse_sum_seconds"] = 0.0
        stats["llvm_optimize_sum_seconds"] = 0.0
        stats["llvm_emit_sum_seconds"] = 0.0
        stats["line_table_sum_seconds"] = 0.0
        stats["cache_store_sum_seconds"] = 0.0
        stats["pipeline_overlap_seconds"] = 0.0
        stats["backend_span_seconds"] = 0.0
        stats["methods_analyzed"] = 0
        stats["codegen_modules_attempted"] = 0
        stats["ir_bytes_generated"] = 0
        stats["ir_cache_hits"] = 0
        stats["metadata_modules"] = 0
        stats["reachability_outer_passes"] = 0
        stats["reachability_summary_hits"] = 0
        stats["reachability_summary_misses"] = 0
        stats["reachability_summary_recorded"] = 0
        stats["reachability_summary_loaded"] = 0
        stats["reachability_summary_verified_passes"] = 0
        stats["reachability_summary_delta_writes"] = 0
        stats["reachability_summary_full_writes"] = 0
        stats["reachability_summary_delta_rewrites"] = 0
        stats["reachability_summary_full_compactions"] = 0
        for key in [
            "reachability_summary_load_seconds", "reachability_summary_save_seconds",
            "reachability_summary_decode_seconds", "reachability_summary_replay_seconds",
            "reachability_summary_scan_seconds", "reachability_summary_drain_seconds",
            "reachability_summary_start_seconds",
        ] {
            stats[key] = 0.0
        }
        stats["reachability_summary_scan_calls"] = 0
        stats["link_skipped"] = true
        stats["up_to_date"] = true
        stats["peak_rss_bytes"] = peakResidentSetBytes()
        var times = phases.mapValues { _ in 0.0 }
        times["toolchain"] = toolchainSeconds
        times["fingerprint_before"] = fingerprintSeconds
        times["fingerprint_after"] = 0.0
        times["total"] = seconds
        stats["seconds"] = times
        return try JSONSerialization.data(withJSONObject: stats, options: [.prettyPrinted, .sortedKeys])
    }
}

/// Changes when a file is replaced or written to. Nil if there is none.
func fileIdentity(_ path: String) -> String? {
    guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
        let size = attributes[.size] as? NSNumber, let modified = attributes[.modificationDate] as? Date
    else { return nil }
    let number = (attributes[.systemFileNumber] as? NSNumber)?.stringValue ?? ""
    return "\(size) \(modified.timeIntervalSinceReferenceDate) \(number)"
}

/// That of the executable, or of all files of a Swift package.
func outputIdentity(_ request: BuildRequest, toolchain: ToolchainReport) -> String? {
    guard let library = request.swiftLibrary else { return fileIdentity(request.output) }
    let layout = SwiftPackageLayout(library, target: toolchain.targetTriple)
    let paths = layout.slicePaths
    let identities = paths.compactMap { fileIdentity(layout.directory.appendingPathComponent($0).path) }
    return identities.count == paths.count ? identities.joined(separator: "\n") : nil
}

/// Variables that change what Clang makes of the same arguments.
let clangEnvironment: [String] = [
    "CPATH", "C_INCLUDE_PATH", "DEVELOPER_DIR", "LIBRARY_PATH", "MACOSX_DEPLOYMENT_TARGET", "SDKROOT",
].map { "\($0)=\(ProcessInfo.processInfo.environment[$0] ?? "")" }

/// A digest of everything a build depends on: the compiler itself, the
/// options, the toolchain, the JDK, and the contents of the inputs, the
/// libraries and the runtime. Nil if something cannot be read, which the
/// build then reports.
func fingerprint(
    of request: BuildRequest, toolchain: ToolchainReport,
    digests: DigestCache = DigestCache(cacheDir: nil, key: [])
) -> String? {
    guard let compiler = compilerDigest(digests) else { return nil }
    var parts = [
        compiler, Toolchain.version, String(Toolchain.runtimeABIVersion),
        toolchain.clang.path, digests.digest(of: toolchain.clang.path) ?? "", toolchain.clangVersion,
        toolchain.targetTriple,
        canonicalOutputPath(request.output), request.mainClass ?? "", request.inventory.rawValue,
        String(request.defaultJDKAdmits), String(request.inferApplicationReflection), String(request.reflectionStrict), "\(request.reflection)", "\(request.optimization)", request.profile.rawValue,
        "\(request.missingClasses)", String(request.springClasses), String(request.recordsCoverage), String(request.javaIR), request.jdkHome ?? "",
    ]
    // Apart, because one literal is too much for the type checker of Swift 6.2.
    parts += [
        llvmVersion, request.emitIR ?? "", request.springAot.rawValue,
        request.springAotApplication ?? "", request.resourceMode.rawValue,
    ]
    parts.append(ProcessInfo.processInfo.environment[InstructionSelector.variable] ?? "")
    for list in [
        clangEnvironment, [String(loopStripLength)], request.sharedPackages.map { "\($0)" }, request.admits, request.libs, request.shadowLibs, request.inputs, request.reflectionConfig,
        request.swiftLibrary.map { [$0.name] + $0.exports + $0.targets } ?? [],
    ] {
        parts.append(String(list.count))
        parts += list
    }
    if let home = request.jdkHome {
        parts += platformKeyParts(javaHome: home, source: request.platformSource, digests: digests)
    }
    var files = [request.runtimeDir] + request.inputs + request.reflectionConfig
    for path in files {
        guard let contents = contentParts(of: path, digests: digests) else { return nil }
        parts.append(String(contents.count))
        parts += contents
    }
    for lib in request.libs {
        guard let contents = contentParts(of: lib, digests: digests),
            let info = try? loadLibInfo(path: lib, target: nil)
        else { return nil }
        let meta = info.meta
        parts.append(String(contents.count))
        parts += contents
        // Packs can contain hundreds of megabytes of archive, which `digests`
        // reads only when it may have changed.
        parts += [info.archive, digests.digest(of: info.archive) ?? "", meta.archiveSha256 ?? ""]
    }
    return cacheKey(parts: parts)
}

/// Content digest of a file or directory tree, independent of its path.
/// Nil when the path cannot be read. Used by dependency-pack cache keys.
func contentDigest(of path: String, digests: DigestCache? = nil) -> String? {
    guard let parts = contentParts(of: path, digests: digests ?? DigestCache(cacheDir: nil, key: [])) else { return nil }
    return cacheKey(parts: parts)
}

/// Names and digests of the files at a path.
func contentParts(of path: String, digests: DigestCache) -> [String]? {
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return nil }
    guard isDirectory.boolValue else { return digests.digest(of: path).map { [$0] } }
    guard let names = FileManager.default.enumerator(atPath: path)?.compactMap({ $0 as? String }) else { return nil }
    var parts: [String] = []
    for name in names.sorted() {
        let file = path + "/" + name
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file, isDirectory: &isDirectory) else {
            // A link to nothing. The build decides whether that matters.
            parts += [name, "missing"]
            continue
        }
        if isDirectory.boolValue {
            parts += [name, "directory"]
        } else {
            guard let digest = digests.digest(of: file) else { return nil }
            parts += [name, digest]
        }
    }
    return parts
}
