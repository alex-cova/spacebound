import Foundation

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
    /// concatenation passes its values as they are.
    public static let runtimeABIVersion = 19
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

/// `probeToolchain` for commands that compile: the target triple keys the
/// cache and library metadata, so a failed `-dumpmachine` is an error.
public func probeBuildToolchain(explicitClangPath: String?) throws -> ToolchainReport {
    try probeToolchain(explicitClangPath: explicitClangPath, requireTriple: true)
}

private func probeToolchain(explicitClangPath: String?, requireTriple: Bool) throws -> ToolchainReport {
    let clang = try Clang.resolve(explicitPath: explicitClangPath)
    // Only `spacebound version` shows it, and asking takes time in every build.
    let swiftVersion =
        requireTriple
        ? "unknown (not asked)"
        : findOnPath("swift").flatMap { try? captureOutput($0, ["--version"]).firstLine }
            ?? "unknown (swift not on PATH)"
    let clangVersion =
        (try? captureOutput(clang.path, ["--version"]).firstLine)
        ?? "unknown (clang --version failed)"
    let triple: String
    do {
        triple = try captureOutput(clang.path, ["-dumpmachine"]).trimmed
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
        swiftVersion: swiftVersion,
        clang: clang,
        clangVersion: clangVersion,
        targetTriple: triple
    )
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
