import Cache
import Foundation
import BuildSupport

/// Product-wide version constants. The object-key and link-manifest
/// computations (milestone 6) consume these, so they live in Driver.
public enum Toolchain {
    /// Spacebound release version, printed by `spacebound version`.
    public static let version = "0.1.0"
    /// Version of the C runtime ABI in `runtime/`. Bumped whenever the
    /// runtime interface changes in a way that invalidates cached objects.
    /// Libraries record it and are rejected when it differs. 2: four-state
    /// class initialization guards and vtables that never name omitted bodies.
    /// 3: reflection bundles. 4: bundles carry class modifiers and nest hosts.
    /// 5: bundles carry runtime annotation rows. 6: stream hooks take vtable
    /// slots. 7: class metadata carries a reference map and modules register
    /// their static roots for the garbage collector. 8: class metadata starts
    /// with an object header, because it is also the java.lang.Class object.
    /// 9: runtime functions for interface calls on built-in receivers.
    /// 10: weak references in reference maps, and vtable slots for the
    /// methods exceptions inherit from Throwable. 11: System.out and System.err
    /// are objects. 12: classes that extend Thread, whose own fields start after
    /// the runtime's. 13: handlers of URLs are compiled classes.
    /// 14: the class of boolean arrays is a symbol. 15: elements of arrays and
    /// fields take the bytes of their type, and reflection reads fields at
    /// their address. 16: each place with a literal keeps its String. 18: a call
    /// that can meet a proxy goes through a function of the interface. 19: a
    /// concatenation passes its values as they are. 26: the runtime's Thread and
    /// its replacement classes changed for JDK 22 to 27, and the function behind
    /// JavaLangAccess.getBytesNoRepl is gone. 27: UnixNativeDispatcher.utimensat,
    /// ContinuationSupport and the JDK 25 console replacement.
    public static let runtimeABIVersion = 27
}

/// Complete toolchain description reported by `spacebound version` and
/// recorded in every build report and cache key.
public struct ToolchainReport: Sendable {
    public let spaceboundVersion: String
    public let runtimeABIVersion: Int
    public let swiftVersion: String
    public let clang: ResolvedClang
    public let clangVersion: String
    public internal(set) var targetTriple: String

    public init(
        spaceboundVersion: String = Toolchain.version,
        runtimeABIVersion: Int = Toolchain.runtimeABIVersion,
        swiftVersion: String,
        clang: ResolvedClang,
        clangVersion: String,
        targetTriple: String
    ) {
        self.spaceboundVersion = spaceboundVersion
        self.runtimeABIVersion = runtimeABIVersion
        self.swiftVersion = swiftVersion
        self.clang = clang
        self.clangVersion = clangVersion
        self.targetTriple = targetTriple
    }
}

/// Probe the toolchain: Swift version, Clang location/version/target.
/// Never throws: unprobable fields degrade to `"unknown (<reason>)"`
/// so `spacebound version` always succeeds when Clang discovery succeeds.
public func probeToolchain(explicitClangPath: String?) throws -> ToolchainReport {
    try probeToolchain(explicitClangPath: explicitClangPath, requireTriple: false)
}

/// Extra identity of the real compiler behind a shim such as Apple's
/// `/usr/bin/clang`: the shim itself does not change when `xcode-select`
/// switches developer directories or Xcode is updated.
private func clangCompilerIdentity(_ clang: ResolvedClang) -> [String] {
    var parts: [String] = [fileIdentity(clang.path) ?? ""]
    #if os(macOS)
    let resolved = URL(fileURLWithPath: clang.path).resolvingSymlinksInPath().path
    parts.append(resolved)
    parts.append(fileIdentity(resolved) ?? "")
    var developerDir = ProcessInfo.processInfo.environment["DEVELOPER_DIR"]
    if developerDir == nil,
        let selected = try? FileManager.default.destinationOfSymbolicLink(
            atPath: "/var/db/xcode_select_link")
    {
        developerDir = selected
    }
    if let developerDir, !developerDir.isEmpty {
        parts.append("DEVELOPER_DIR=\(developerDir)")
        let toolchainClang = URL(fileURLWithPath: developerDir, isDirectory: true)
            .appendingPathComponent("Toolchains/XcodeDefault.xctoolchain/usr/bin/clang").path
        parts.append(toolchainClang)
        parts.append(fileIdentity(toolchainClang) ?? "")
    }
    #endif
    return parts
}

func currentClangVersion(_ clang: ResolvedClang) -> String {
    (try? captureOutput(clang.path, ["--version"]).firstLine)
        ?? "unknown (clang --version failed)"
}

/// `probeToolchain` for commands that compile: the target triple keys the
/// cache and library metadata, so a failed `-dumpmachine` is an error.
///
/// With a cache directory, the target triple is remembered under the Clang
/// binary's path, file identity, the real compiler behind a shim, and the
/// environment that can change what it reports. `--version` is still asked
/// on every build: a wrapper script at a fixed path can select another
/// compiler without changing its own file identity, and a stale version
/// string would key objects from the old compiler as if they were current.
public func probeBuildToolchain(explicitClangPath: String?, cacheDir: String? = nil) throws -> ToolchainReport {
    let clang = try Clang.resolve(explicitPath: explicitClangPath)
    if let cacheDir {
        let key = cacheKey(parts: [
            "toolchain-v3", clang.path,
        ] + clangCompilerIdentity(clang) + [
            clangEnvironment.joined(separator: "\u{1F}"),
        ])
        let file = URL(fileURLWithPath: cacheDir, isDirectory: true)
            .appendingPathComponent("builds", isDirectory: true)
            .appendingPathComponent("toolchain-\(key).json")
        struct Cached: Codable {
            var clangVersion: String
            var targetTriple: String
            /// Of the two others. The file stays JSON.
            var check: String

            static func check(_ version: String, _ triple: String) -> String {
                cacheKey(parts: [version, triple])
            }
        }
        let clangVersion = currentClangVersion(clang)
        if let data = try? Data(contentsOf: file),
            let cached = try? JSONDecoder().decode(Cached.self, from: data),
            !cached.clangVersion.isEmpty, !cached.targetTriple.isEmpty,
            cached.clangVersion == clangVersion,
            cached.check == Cached.check(cached.clangVersion, cached.targetTriple)
        {
            try? FileManager.default.setAttributes(
                [.modificationDate: Date()], ofItemAtPath: file.path)
            return ToolchainReport(
                swiftVersion: "unknown (not asked)", clang: clang,
                clangVersion: clangVersion, targetTriple: cached.targetTriple)
        }
        let probed = try probeToolchainWith(
            clang: clang, clangVersion: clangVersion, requireTriple: true)
        let cached = Cached(
            clangVersion: probed.clangVersion, targetTriple: probed.targetTriple,
            check: Cached.check(probed.clangVersion, probed.targetTriple))
        if let data = try? JSONEncoder().encode(cached) {
            try? FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        return probed
    }
    return try probeToolchainWith(
        clang: clang, clangVersion: currentClangVersion(clang), requireTriple: true)
}

private func probeToolchainWith(
    clang: ResolvedClang, clangVersion: String, requireTriple: Bool,
    swiftVersion: String = "unknown (not asked)"
) throws -> ToolchainReport {
    let triple: String
    do {
        triple = defaultTarget(try captureOutput(clang.path, ["-dumpmachine"]).trimmed)
    } catch {
        if requireTriple {
            throw BuildError.io("cannot determine the target triple: \(clang.path) -dumpmachine failed: \(error)")
        }
        triple = "unknown (clang -dumpmachine failed)"
    }
    if triple.isEmpty, requireTriple {
        throw BuildError.io("cannot determine the target triple: \(clang.path) -dumpmachine printed nothing")
    }
    return ToolchainReport(
        swiftVersion: swiftVersion, clang: clang,
        clangVersion: clangVersion, targetTriple: triple)
}

private func probeToolchain(explicitClangPath: String?, requireTriple: Bool) throws -> ToolchainReport {
    let clang = try Clang.resolve(explicitPath: explicitClangPath)
    // Only `spacebound version` shows it, and asking takes time in every build.
    let swiftVersion =
        requireTriple
        ? "unknown (not asked)"
        : findOnPath("swift").flatMap { try? captureOutput($0, ["--version"]).firstLine }
            ?? "unknown (swift not on PATH)"
    return try probeToolchainWith(
        clang: clang, clangVersion: currentClangVersion(clang), requireTriple: requireTriple,
        swiftVersion: swiftVersion)
}

private extension String {
    var firstLine: String {
        self.split(separator: "\n", maxSplits: 1).first.map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "unknown (empty output)"
    }

    var trimmed: String {
        self.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
