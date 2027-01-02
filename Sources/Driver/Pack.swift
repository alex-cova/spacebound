import Analysis
import Cache
import ClassFile
import Foundation
import ZIPFoundation
import BuildSupport

/// One compiled library file in a dependency pack.
public struct PackLibrary: Codable, Sendable, Hashable {
    /// Path relative to the pack directory, e.g. `libs/spring.sbmeta`.
    public var path: String
    public var metaSha256: String
    public var archiveSha256: String?
    public var classes: Int

    public init(path: String, metaSha256: String, archiveSha256: String?, classes: Int) {
        self.path = path
        self.metaSha256 = metaSha256
        self.archiveSha256 = archiveSha256
        self.classes = classes
    }
}

/// Non-class resources collected from the pack's dependency inputs.
public struct PackResources: Codable, Sendable, Hashable {
    /// Path relative to the pack directory, e.g. `resources.zip`.
    public var path: String
    public var sha256: String
    public var entries: Int

    public init(path: String, sha256: String, entries: Int) {
        self.path = path
        self.sha256 = sha256
        self.entries = entries
    }
}

/// One input that contributed to a pack, for provenance and debugging.
public struct PackInput: Codable, Sendable, Hashable {
    public var path: String
    public var contentDigest: String
    /// `dependency`, `project`, or `library`.
    public var role: String

    public init(path: String, contentDigest: String, role: String) {
        self.path = path
        self.contentDigest = contentDigest
        self.role = role
    }
}

/// Options that determined a pack's contents.
public struct PackOptions: Codable, Sendable, Hashable {
    public var reflection: String
    public var reflectionStrict: Bool
    public var missingClasses: String
    public var springClasses: Bool
    public var defaultJDKAdmits: Bool
    public var optimization: String
    public var roots: [String]
    public var admits: [String]
    public var includeClasses: [String]

    public init(
        reflection: String, reflectionStrict: Bool, missingClasses: String,
        springClasses: Bool, defaultJDKAdmits: Bool, optimization: String,
        roots: [String], admits: [String], includeClasses: [String]
    ) {
        self.reflection = reflection
        self.reflectionStrict = reflectionStrict
        self.missingClasses = missingClasses
        self.springClasses = springClasses
        self.defaultJDKAdmits = defaultJDKAdmits
        self.optimization = optimization
        self.roots = roots
        self.admits = admits
        self.includeClasses = includeClasses
    }
}

/// Manifest (`pack.json`) for a cached dependency pack. A pack is a set of
/// precompiled `.sbmeta` libraries plus archives, ordered for linking, that
/// can be shared by projects using the same dependencies.
public struct PackMeta: Codable, Sendable {
    public var format: Int
    public var name: String
    public var key: String
    public var target: String
    public var runtimeABI: Int
    public var libraries: [PackLibrary]
    public var classes: Int
    /// Explicit roots, if any. A probe-derived pack keeps its full root list
    /// in the `.sbmeta`; the manifest records its count to stay small.
    public var roots: [String]
    public var rootCount: Int?
    public var options: PackOptions
    public var inputs: [PackInput]
    public var openjdk: OpenJDKIdentity?
    public var resources: PackResources?

    public init(
        format: Int = 1, name: String, key: String, target: String, runtimeABI: Int,
        libraries: [PackLibrary], classes: Int, roots: [String], rootCount: Int? = nil,
        options: PackOptions, inputs: [PackInput], openjdk: OpenJDKIdentity? = nil,
        resources: PackResources? = nil
    ) {
        self.format = format
        self.name = name
        self.key = key
        self.target = target
        self.runtimeABI = runtimeABI
        self.libraries = libraries
        self.classes = classes
        self.roots = roots
        self.rootCount = rootCount
        self.options = options
        self.inputs = inputs
        self.openjdk = openjdk
        self.resources = resources
    }
}

/// A resolved pack: its manifest, directory, absolute `.sbmeta` paths in
/// link order, and the resource archive when present.
public struct ResolvedPack: Sendable {
    public var meta: PackMeta
    public var directory: String
    public var libraries: [String]
    public var resources: String?
}

/// Request for `spacebound pack create`.
public struct PackCreateRequest: Sendable {
    public var name: String
    public var inputs: [String]
    /// Inputs of a project used only to derive reachable dependency roots
    /// (for example an application's classes next to its dependency jars).
    public var projectInputs: [String]
    public var mainClass: String?
    public var libs: [String]
    public var packs: [String]
    public var cacheDir: String
    public var runtimeDir: String
    public var jdkHome: String?
    /// Where the classes of the JDK are read from.
    public var platformSource: PlatformSource = .auto
    public var admits: [String]
    public var roots: [String]
    public var includeClasses: [String]
    /// Nil uses the build default in project-probe mode and off otherwise.
    public var defaultJDKAdmits: Bool?
    public var reflection: ReflectionMode
    public var reflectionStrict: Bool
    public var missingClasses: MissingClassesMode
    public var springClasses: Bool
    public var optimization: OptimizationLevel
    public var jobs: Int?
    public var clang: String?
    public var verbose: Bool
    public var statsJson: String?

    public init(
        name: String, inputs: [String] = [], projectInputs: [String] = [],
        mainClass: String? = nil, libs: [String] = [], packs: [String] = [],
        cacheDir: String, runtimeDir: String, jdkHome: String? = nil,
        admits: [String] = [], roots: [String] = [], includeClasses: [String] = [],
        defaultJDKAdmits: Bool? = nil, reflection: ReflectionMode = .minimal,
        reflectionStrict: Bool = false, missingClasses: MissingClassesMode = .error,
        springClasses: Bool = false, optimization: OptimizationLevel = .none,
        jobs: Int? = nil, clang: String? = nil, verbose: Bool = false,
        statsJson: String? = nil
    ) {
        self.name = name
        self.inputs = inputs
        self.projectInputs = projectInputs
        self.mainClass = mainClass
        self.libs = libs
        self.packs = packs
        self.cacheDir = cacheDir
        self.runtimeDir = runtimeDir
        self.jdkHome = jdkHome
        self.admits = admits
        self.roots = roots
        self.includeClasses = includeClasses
        self.defaultJDKAdmits = defaultJDKAdmits
        self.reflection = reflection
        self.reflectionStrict = reflectionStrict
        self.missingClasses = missingClasses
        self.springClasses = springClasses
        self.optimization = optimization
        self.jobs = jobs
        self.clang = clang
        self.verbose = verbose
        self.statsJson = statsJson
    }
}

public struct PackCreateOutcome: Codable, Sendable {
    public var name: String
    public var key: String
    public var path: String
    public var reused: Bool
    public var classes: Int
    public var libraries: Int
    public var seconds: Double
}

private func fileSHA256(_ path: String) throws -> String {
    let data: Data
    do {
        data = try Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
    } catch {
        throw BuildError.io("cannot read \(path): \(error)")
    }
    return data.withUnsafeBytes { SHA256.hex($0) }
}

private func safePackName(_ name: String) throws -> String {
    guard !name.isEmpty,
        name.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]*$", options: .regularExpression) != nil
    else {
        throw BuildError.io(
            "spacebound: pack name must use letters, digits, '.', '_' or '-' (got `\(name)`)")
    }
    return name
}

private func packsRoot(cacheDir: String) -> URL {
    URL(fileURLWithPath: cacheDir, isDirectory: true)
        .appendingPathComponent("packs", isDirectory: true)
}

/// Directory of the current version of a named pack, if any.
public func packDirectory(named name: String, cacheDir: String) throws -> String? {
    let safe = try safePackName(name)
    let nameDir = packsRoot(cacheDir: cacheDir).appendingPathComponent(safe, isDirectory: true)
    let current = nameDir.appendingPathComponent("current.json")
    guard let data = try? Data(contentsOf: current),
        let meta = try? JSONDecoder().decode(PackMeta.self, from: data)
    else { return nil }
    return nameDir.appendingPathComponent(meta.key, isDirectory: true).path
}

/// Resolve a pack by cache name or direct directory/manifest path.
public func resolvePackReference(_ reference: String, cacheDir: String) throws -> ResolvedPack {
    let trimmed = reference.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
        throw BuildError.io("spacebound: empty dependency pack reference")
    }
    let fm = FileManager.default
    var entryDir: URL
    var manifestURL: URL
    var isDirectory: ObjCBool = false
    if fm.fileExists(atPath: trimmed, isDirectory: &isDirectory) {
        if isDirectory.boolValue {
            entryDir = URL(fileURLWithPath: trimmed, isDirectory: true)
            manifestURL = entryDir.appendingPathComponent("pack.json")
        } else {
            manifestURL = URL(fileURLWithPath: trimmed)
            entryDir = manifestURL.deletingLastPathComponent()
        }
    } else {
        let safe = try safePackName(trimmed)
        let nameDir = packsRoot(cacheDir: cacheDir).appendingPathComponent(safe, isDirectory: true)
        let current = nameDir.appendingPathComponent("current.json")
        guard let data = try? Data(contentsOf: current) else {
            throw BuildError.io(
                "spacebound: dependency pack `\(trimmed)` not found under \(packsRoot(cacheDir: cacheDir).path)")
        }
        let meta: PackMeta
        do {
            meta = try JSONDecoder().decode(PackMeta.self, from: data)
        } catch {
            throw BuildError.io("cannot parse dependency pack \(current.path): \(error)")
        }
        entryDir = nameDir.appendingPathComponent(meta.key, isDirectory: true)
        manifestURL = entryDir.appendingPathComponent("pack.json")
    }
    let data: Data
    do {
        data = try Data(contentsOf: manifestURL)
    } catch {
        throw BuildError.io("cannot read dependency pack \(manifestURL.path): \(error)")
    }
    let meta: PackMeta
    do {
        meta = try JSONDecoder().decode(PackMeta.self, from: data)
    } catch {
        throw BuildError.io("cannot parse dependency pack \(manifestURL.path): \(error)")
    }
    guard meta.format == 1 else {
        throw BuildError.io(
            "\(manifestURL.path): unsupported dependency pack format \(meta.format) (need 1)")
    }
    guard meta.runtimeABI == Toolchain.runtimeABIVersion else {
        throw BuildError.io(
            "\(manifestURL.path): runtime ABI \(meta.runtimeABI), this build uses "
                + "\(Toolchain.runtimeABIVersion); recreate the pack")
    }
    guard !meta.libraries.isEmpty else {
        throw BuildError.io("\(manifestURL.path): dependency pack has no libraries")
    }
    var libraries: [String] = []
    for library in meta.libraries {
        let path = entryDir.appendingPathComponent(library.path).path
        guard FileManager.default.fileExists(atPath: path) else {
            throw BuildError.io(
                "\(manifestURL.path): library \(library.path) is missing; recreate the pack")
        }
        let digest: String
        do {
            digest = try fileSHA256(path)
        } catch {
            throw BuildError.io("\(manifestURL.path): cannot read \(library.path): \(error)")
        }
        guard digest == library.metaSha256 else {
            throw BuildError.io(
                "\(manifestURL.path): library \(library.path) does not match its recorded digest; recreate the pack")
        }
        libraries.append(path)
    }
    var resourcePath: String?
    if let resources = meta.resources {
        let path = entryDir.appendingPathComponent(resources.path).path
        guard FileManager.default.fileExists(atPath: path) else {
            throw BuildError.io(
                "\(manifestURL.path): resource archive \(resources.path) is missing; recreate the pack")
        }
        let digest: String
        do {
            digest = try fileSHA256(path)
        } catch {
            throw BuildError.io("\(manifestURL.path): cannot read \(resources.path): \(error)")
        }
        guard digest == resources.sha256 else {
            throw BuildError.io(
                "\(manifestURL.path): resource archive \(resources.path) does not match its recorded digest; recreate the pack")
        }
        resourcePath = path
    }
    return ResolvedPack(
        meta: meta, directory: entryDir.path, libraries: libraries, resources: resourcePath)
}

private func writePackResources(paths: [String], to output: URL) throws -> PackResources? {
    var seen = Set<String>()
    var entries: [(name: String, data: Data)] = []
    for path in paths {
        let resources = (try? ClassSource.resources(
            path: path, root: "", includeClassBytes: [])) ?? []
        for resource in resources {
            guard let data = resource.data, !resource.name.isEmpty,
                !resource.name.hasSuffix(".class"), !resource.name.hasSuffix(".jar"),
                !resource.name.hasSuffix(".zip"), seen.insert(resource.name).inserted
            else { continue }
            entries.append((resource.name, data))
        }
    }
    guard !entries.isEmpty else { return nil }
    entries.sort { $0.name < $1.name }
    try FileManager.default.createDirectory(
        at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
    do {
        let archive = try Archive(url: output, accessMode: .create)
        for entry in entries {
            let data = entry.data
            try archive.addEntry(
                with: entry.name, type: .file, uncompressedSize: Int64(data.count),
                compressionMethod: .deflate
            ) { position, size in
                let start = Int(position)
                let end = min(start + size, data.count)
                return start < end ? data.subdata(in: start ..< end) : Data()
            }
        }
    }
    return PackResources(
        path: output.lastPathComponent, sha256: try fileSHA256(output.path), entries: entries.count)
}

private struct PackProbeDeadInvoke: Decodable {
    var caller: String
    var owner: String
    var name: String
    var descriptor: String
    var conversion: String
}

private struct PackProbeFeatures: Decodable {
    var reads_generics: Bool?
    var converts_charsets: Bool?
    var finds_other_charsets: Bool?
    var finds_resources: Bool?
    var makes_proxies: Bool?
}

private struct PackProbeReport: Decodable {
    var methods: [String]
    var classes: [String]
    var dead_invokes: [PackProbeDeadInvoke]?
    var features: PackProbeFeatures?
}

private func inputClassNames(
    _ inputs: [String], target: String? = nil
) throws -> Set<String> {
    guard !inputs.isEmpty else { return [] }
    let universe = try prepareUniverse(
        inputs: inputs, libs: [], verbose: false, target: target)
    return Set(universe.app.keys).union(universe.lazyCatalog?.indexedBinaryNames() ?? [])
}

private func copyPackLibrary(
    metaPath: String, into directory: URL, relativeTo staging: URL
) throws -> (stagedMeta: String, relative: String, archiveSha256: String?, classes: Int) {
    let loaded = try loadLibInfo(path: metaPath, target: nil)
    let fm = FileManager.default
    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    let metaName = URL(fileURLWithPath: metaPath).lastPathComponent
    let archiveName = loaded.meta.archive
    let stagedMeta = directory.appendingPathComponent(metaName)
    let stagedArchive = directory.appendingPathComponent(archiveName)
    do {
        try fm.copyItem(at: URL(fileURLWithPath: metaPath), to: stagedMeta)
        try fm.copyItem(at: URL(fileURLWithPath: loaded.archive), to: stagedArchive)
    } catch {
        throw BuildError.io("cannot stage library \(metaPath): \(error)")
    }
    let archiveDigest: String?
    if let expected = loaded.meta.archiveSha256 {
        archiveDigest = expected
    } else {
        archiveDigest = try fileSHA256(stagedArchive.path)
    }
    let prefix = staging.path.hasSuffix("/") ? staging.path : staging.path + "/"
    let relative = stagedMeta.path.hasPrefix(prefix)
        ? String(stagedMeta.path.dropFirst(prefix.count)) : stagedMeta.path
    return (stagedMeta.path, relative, archiveDigest, loaded.meta.classes.count)
}

private func jdkKeyParts(_ javaHome: String?, source: PlatformSource) -> [String] {
    guard let javaHome, !javaHome.isEmpty else { return [] }
    let home = URL(fileURLWithPath: javaHome).resolvingSymlinksInPath().path
    var parts = ["jdk", home]
    for file in [home + "/release", home + "/bin/java"] {
        parts += [file, contentDigest(of: file) ?? ""]
    }
    return parts + platformKeyParts(javaHome: home, source: source)
}

/// Create (or reuse from cache) a dependency pack. With `--from-project`
/// (`projectInputs`), the project builds a reachability probe over the
/// project and dependency inputs; every reached dependency or JDK method is
/// then rooted into the pack's `.sbmeta`, so Spring framework code and its
/// JDK dependencies are precompiled once and reused by other projects.
public func runPackCreate(_ request: PackCreateRequest) throws -> PackCreateOutcome {
    try onCompilerStack { try makePack(request) }
}

private func makePack(_ request: PackCreateRequest) throws -> PackCreateOutcome {
    let home = resolveJDKHome(explicit: request.jdkHome)
    return try ClassSource.$release.withValue(home.map { featureRelease(javaHome: $0) } ?? 21) {
        try createPack(request)
    }
}

private func createPack(_ request: PackCreateRequest) throws -> PackCreateOutcome {
    var request = request
    request.jobs = try effectiveJobs(request.jobs)
    let started = Date()
    let name = try safePackName(request.name)
    let useDefaultJDK = request.defaultJDKAdmits ?? !request.projectInputs.isEmpty
    if request.inputs.isEmpty && request.admits.isEmpty && !useDefaultJDK {
        throw BuildError.noInputs
    }
    if request.reflectionStrict && request.reflection != .inferred {
        throw BuildError.io("spacebound: --reflection-strict requires --reflection=inferred")
    }
    if request.inputs.isEmpty && request.projectInputs.isEmpty && request.roots.isEmpty
        && request.reflection != .full
    {
        throw BuildError.io("spacebound: pack create needs input files or --root")
    }

    // Resolve upstream libraries and packs, checking they are readable.
    var upstreamPaths: [String] = []
    var upstreamResourcePaths: [String] = []
    var seenUpstream = Set<String>()
    func addUpstream(_ path: String) throws {
        let canonical = URL(fileURLWithPath: path).standardizedFileURL.path
        let loaded = try loadLibInfo(path: canonical, target: nil)
        let identity = (contentDigest(of: canonical) ?? canonical)
            + ":" + (contentDigest(of: loaded.archive) ?? loaded.archive)
        guard seenUpstream.insert(identity).inserted else { return }
        upstreamPaths.append(canonical)
    }
    for lib in request.libs { try addUpstream(lib) }
    for reference in request.packs {
        let resolved = try resolvePackReference(reference, cacheDir: request.cacheDir)
        for lib in resolved.libraries { try addUpstream(lib) }
        if let resources = resolved.resources, !upstreamResourcePaths.contains(resources) {
            upstreamResourcePaths.append(resources)
        }
    }

    // Input digests and toolchain identity determine the content address.
    var inputDigests: [(path: String, digest: String, role: String)] = []
    for path in request.inputs {
        guard let digest = contentDigest(of: path) else {
            throw BuildError.io("cannot read pack input \(path)")
        }
        inputDigests.append((path, digest, "dependency"))
    }
    for path in request.projectInputs {
        guard let digest = contentDigest(of: path) else {
            throw BuildError.io("cannot read project input \(path)")
        }
        inputDigests.append((path, digest, "project"))
    }
    let resolvedJDK = resolveJDKHome(explicit: request.jdkHome)
    let toolchain = try probeBuildToolchain(
        explicitClangPath: request.clang, cacheDir: request.cacheDir)
    let compilerIdentity = compilerDigest(nil) ?? ""

    var keyParts: [String] = [
        "dependency-pack-v1", Toolchain.version, String(Toolchain.runtimeABIVersion),
        compilerIdentity, toolchain.clang.path, toolchain.clangVersion, toolchain.targetTriple,
        "optimization:\(request.optimization.rawValue)",
        "reflection:\(request.reflection.rawValue)",
        "reflection-strict:\(request.reflectionStrict)",
        "missing:\(request.missingClasses.rawValue)",
        "spring:\(request.springClasses)",
        "default-jdk:\(useDefaultJDK)",
        "isel:\(ProcessInfo.processInfo.environment[InstructionSelector.variable] ?? "")",
        "main-class:\(request.mainClass ?? "")",
        "inputs:\(inputDigests.count)",
    ]
    for input in inputDigests {
        keyParts += [input.role, input.digest]
    }
    keyParts.append("upstream:\(upstreamPaths.count)")
    for path in upstreamPaths {
        let loaded = try loadLibInfo(path: path, target: nil)
        keyParts += [
            contentDigest(of: path) ?? "",
            contentDigest(of: loaded.archive) ?? "",
        ]
    }
    keyParts.append("upstream-resources:\(upstreamResourcePaths.count)")
    for path in upstreamResourcePaths {
        keyParts.append(contentDigest(of: path) ?? "")
    }
    keyParts.append("roots:\(request.roots.count)")
    keyParts += request.roots
    keyParts.append("admits:\(request.admits.count)")
    keyParts += request.admits.map(binaryClassName)
    keyParts.append("include:\(request.includeClasses.count)")
    keyParts += request.includeClasses.map(binaryClassName)
    keyParts += jdkKeyParts(resolvedJDK, source: request.platformSource)
    let key = cacheKey(parts: keyParts)

    let nameDir = packsRoot(cacheDir: request.cacheDir).appendingPathComponent(name, isDirectory: true)
    let entryDir = nameDir.appendingPathComponent(key, isDirectory: true)
    let currentURL = nameDir.appendingPathComponent("current.json")
    let fm = FileManager.default

    func publishCurrent(_ meta: PackMeta) throws {
        do {
            try fm.createDirectory(at: nameDir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(meta)
            try data.write(to: currentURL, options: .atomic)
        } catch {
            throw BuildError.io("cannot update \(currentURL.path): \(error)")
        }
    }

    if let data = try? Data(contentsOf: entryDir.appendingPathComponent("pack.json")),
        let existing = try? JSONDecoder().decode(PackMeta.self, from: data),
        existing.format == 1, existing.key == key
    {
        var valid = true
        do {
            let resolved = try resolvePackReference(entryDir.path, cacheDir: request.cacheDir)
            for lib in resolved.libraries {
                _ = try loadLibInfo(path: lib, target: toolchain.targetTriple)
            }
            try publishCurrent(existing)
        } catch {
            valid = false
        }
        if valid {
            let outcome = PackCreateOutcome(
                name: name, key: key, path: entryDir.path, reused: true,
                classes: existing.classes, libraries: existing.libraries.count,
                seconds: Date().timeIntervalSince(started))
            if request.verbose { print("spacebound: pack \(name) reused at \(entryDir.path)") }
            if let statsPath = request.statsJson {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(outcome).write(
                    to: URL(fileURLWithPath: statsPath), options: .atomic)
            }
            return outcome
        }
    }

    try fm.createDirectory(at: nameDir, withIntermediateDirectories: true)
    let staging = nameDir.appendingPathComponent(".tmp-\(UUID().uuidString)", isDirectory: true)
    let stagingLibs = staging.appendingPathComponent("libs", isDirectory: true)
    var keepStaging = false
    defer { if !keepStaging { try? fm.removeItem(at: staging) } }
    do {
        try fm.createDirectory(at: stagingLibs, withIntermediateDirectories: true)
    } catch {
        throw BuildError.io("cannot create pack staging directory: \(error)")
    }

    // Stage upstream libraries inside the pack so it is self-contained.
    var libraryManifest: [PackLibrary] = []
    var stagedUpstream: [String] = []
    var totalClasses = 0
    for (index, path) in upstreamPaths.enumerated() {
        let subdir = stagingLibs.appendingPathComponent(String(format: "%02d", index), isDirectory: true)
        let staged = try copyPackLibrary(metaPath: path, into: subdir, relativeTo: staging)
        stagedUpstream.append(staged.stagedMeta)
        libraryManifest.append(PackLibrary(
            path: staged.relative, metaSha256: try fileSHA256(staged.stagedMeta),
            archiveSha256: staged.archiveSha256, classes: staged.classes))
        totalClasses += staged.classes
    }

    var roots = request.roots
    var includes = request.includeClasses
    var admits = request.admits
    var probeRootCount: Int? = nil
    var probeDeadInvokes = Set<DeadInvoke>()
    var probeFeatures: LibRuntimeFeatures? = nil

    if !request.projectInputs.isEmpty {
        let probePath = fm.temporaryDirectory
            .appendingPathComponent("spacebound-pack-probe-\(UUID().uuidString).json").path
        defer { try? fm.removeItem(atPath: probePath) }
        var probe = BuildRequest(
            output: staging.appendingPathComponent("probe-unused").path,
            mainClass: request.mainClass,
            libs: stagedUpstream,
            cacheDir: request.cacheDir,
            jobs: request.jobs,
            clang: request.clang,
            verbose: request.verbose,
            runtimeDir: request.runtimeDir,
            inputs: request.projectInputs + request.inputs,
            jdkHome: request.jdkHome ?? resolvedJDK,
            admits: request.admits,
            defaultJDKAdmits: useDefaultJDK,
            reflection: request.reflection,
            reflectionStrict: request.reflectionStrict,
            optimization: request.optimization,
            missingClasses: request.missingClasses,
            springClasses: request.springClasses)
        probe.packProbeReport = probePath
        probe.platformSource = request.platformSource
        try runBuild(probe)
        let reportData: Data
        do {
            reportData = try Data(contentsOf: URL(fileURLWithPath: probePath))
        } catch {
            throw BuildError.io("pack probe did not write a report: \(error)")
        }
        let report: PackProbeReport
        do {
            report = try JSONDecoder().decode(PackProbeReport.self, from: reportData)
        } catch {
            throw BuildError.io("cannot parse pack probe report: \(error)")
        }
        let depNames = try inputClassNames(request.inputs, target: toolchain.targetTriple)
        let appNames = try inputClassNames(request.projectInputs, target: toolchain.targetTriple)
        var upstreamNames = Set<String>()
        for path in upstreamPaths {
            let loaded = try loadLibInfo(path: path, target: nil)
            upstreamNames.formUnion(loaded.meta.classes.map(\.name))
        }
        func packable(_ owner: String) -> Bool {
            if depNames.contains(owner) { return true }
            guard isPlatformClassName(owner), !depNames.contains(owner),
                !appNames.contains(owner), !upstreamNames.contains(owner)
            else { return false }
            return true
        }
        var derivedRoots: [String] = []
        for root in report.methods {
            let parsed: MethodRef
            do {
                parsed = try parseRootSpecifier(root)
            } catch {
                continue
            }
            if packable(parsed.className) { derivedRoots.append(canonicalRoot(parsed)) }
        }
        let derivedIncludes = report.classes.filter(packable)
        let derivedAdmits = derivedIncludes.filter {
            isPlatformClassName($0) && !depNames.contains($0)
        }
        var seenRoots = Set(roots)
        for root in derivedRoots where seenRoots.insert(root).inserted { roots.append(root) }
        var seenIncludes = Set(includes.map(binaryClassName))
        for name in derivedIncludes where seenIncludes.insert(name).inserted {
            includes.append(name)
        }
        var seenAdmits = Set(admits.map(binaryClassName))
        for name in derivedAdmits where seenAdmits.insert(name).inserted {
            admits.append(name)
        }
        for dead in report.dead_invokes ?? [] {
            guard let caller = try? parseRootSpecifier(dead.caller) else { continue }
            probeDeadInvokes.insert(DeadInvoke(
                caller: caller, owner: dead.owner, name: dead.name,
                descriptor: dead.descriptor, conversion: dead.conversion))
        }
        if let features = report.features {
            probeFeatures = LibRuntimeFeatures(
                readsGenerics: features.reads_generics ?? false,
                convertsCharsets: features.converts_charsets ?? false,
                findsOtherCharsets: features.finds_other_charsets ?? false,
                findsResources: features.finds_resources ?? false,
                makesProxies: features.makes_proxies ?? false)
        }
        probeRootCount = roots.count
        guard !roots.isEmpty else {
            throw BuildError.io(
                "spacebound: pack probe found no dependency or JDK methods to compile")
        }
        if request.verbose {
            writeStandardError(
                "spacebound: pack probe found \(derivedRoots.count) roots, "
                    + "\(derivedIncludes.count) classes, \(derivedAdmits.count) JDK classes\n")
        }
    }

    let ownLibraryName = name
    let libStatsPath = staging.appendingPathComponent("library-stats.json").path
    var library = LibRequest(
        name: ownLibraryName,
        libs: stagedUpstream,
        cacheDir: request.cacheDir,
        jobs: request.jobs,
        clang: request.clang,
        verbose: request.verbose,
        statsJson: libStatsPath,
        jdkHome: request.jdkHome ?? resolvedJDK,
        admits: admits,
        roots: roots,
        runtimeDir: request.runtimeDir,
        inputs: request.inputs,
        optimization: request.optimization,
        includeClasses: includes,
        reflection: request.reflection,
        reflectionStrict: request.reflectionStrict,
        missingClasses: request.missingClasses,
        springClasses: request.projectInputs.isEmpty ? request.springClasses : false,
        defaultJDKAdmits: useDefaultJDK,
        outputDirectory: stagingLibs.path,
        exactRoots: !request.projectInputs.isEmpty,
        deadInvokes: probeDeadInvokes,
        features: probeFeatures)
    library.platformSource = request.platformSource
    try runLib(library)

    let ownMetaPath = stagingLibs.appendingPathComponent(ownLibraryName + ".sbmeta").path
    let ownLoaded = try loadLibInfo(path: ownMetaPath, target: toolchain.targetTriple)
    let ownRelative = "libs/\(ownLibraryName).sbmeta"
    libraryManifest.append(PackLibrary(
        path: ownRelative,
        metaSha256: try fileSHA256(ownMetaPath),
        archiveSha256: ownLoaded.meta.archiveSha256,
        classes: ownLoaded.meta.classes.count))
    totalClasses += ownLoaded.meta.classes.count

    var provenance: [PackInput] = inputDigests.map {
        PackInput(path: $0.path, contentDigest: $0.digest, role: $0.role)
    }
    for path in upstreamPaths {
        provenance.append(PackInput(
            path: path, contentDigest: contentDigest(of: path) ?? "", role: "library"))
    }
    let openjdk = ownLoaded.meta.openjdk
    let packedResources = try writePackResources(
        paths: request.inputs + upstreamResourcePaths,
        to: staging.appendingPathComponent("resources.zip"))
    let options = PackOptions(
        reflection: request.reflection.rawValue, reflectionStrict: request.reflectionStrict,
        missingClasses: request.missingClasses.rawValue, springClasses: request.springClasses,
        defaultJDKAdmits: useDefaultJDK, optimization: request.optimization.rawValue,
        roots: request.roots, admits: request.admits.map(binaryClassName),
        includeClasses: request.includeClasses)
    let meta = PackMeta(
        name: name, key: key, target: toolchain.targetTriple,
        runtimeABI: Toolchain.runtimeABIVersion, libraries: libraryManifest,
        classes: totalClasses, roots: request.roots, rootCount: probeRootCount,
        options: options, inputs: provenance, openjdk: openjdk, resources: packedResources)
    do {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(meta).write(
            to: staging.appendingPathComponent("pack.json"), options: .atomic)
    } catch {
        throw BuildError.io("cannot write pack manifest: \(error)")
    }

    // Publish atomically; a concurrent creator may have won the same key.
    do {
        if fm.fileExists(atPath: entryDir.path) {
            try? fm.removeItem(at: staging)
        } else {
            try fm.moveItem(at: staging, to: entryDir)
            keepStaging = true
        }
        try publishCurrent(meta)
    } catch {
        throw BuildError.io("cannot publish dependency pack \(entryDir.path): \(error)")
    }

    let outcome = PackCreateOutcome(
        name: name, key: key, path: entryDir.path, reused: false,
        classes: meta.classes, libraries: meta.libraries.count,
        seconds: Date().timeIntervalSince(started))
    if let statsPath = request.statsJson {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(outcome).write(
                to: URL(fileURLWithPath: statsPath), options: .atomic)
        } catch {
            throw BuildError.io("cannot write pack stats JSON: \(error)")
        }
    }
    if request.verbose {
        print("spacebound: wrote dependency pack \(name) (\(meta.classes) classes) at \(entryDir.path)")
    }
    return outcome
}

/// Descriptions of packs currently present in a cache, one per name.
public func listDependencyPacks(cacheDir: String) -> [PackMeta] {
    let root = packsRoot(cacheDir: cacheDir)
    var names: [String] = []
    if let entries = try? FileManager.default.contentsOfDirectory(
        at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
    {
        names = entries.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }.map(\.lastPathComponent).sorted()
    }
    var out: [PackMeta] = []
    for name in names {
        let current = root.appendingPathComponent(name).appendingPathComponent("current.json")
        if let data = try? Data(contentsOf: current),
            let meta = try? JSONDecoder().decode(PackMeta.self, from: data)
        {
            out.append(meta)
        }
    }
    return out
}
