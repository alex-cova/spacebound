import Cache
import ClassFile
import Codegen
import Optimizer
import Analysis
import Foundation
import ZIPFoundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
import BuildSupport
#endif

/// All inputs `spacebound build` needs, including the runtime sources
/// directory (resolved by the CLI from its own bundle resources).
public struct BuildRequest: Sendable {
    public var output: String
    public var mainClass: String?
    public var libs: [String]
    /// Dependency packs (cache names or paths) resolved into `libs` by
    /// `runBuild`. Their classes may shadow matching classes in inputs.
    public var packs: [String]
    /// Metadata paths from `--pack` whose classes shadow input classes.
    public var shadowLibs: [String]
    /// Internal: write the probe closure report here and stop before codegen.
    var packProbeReport: String?
    /// The digests of the files that this build reads.
    var digests: DigestCache?
    public var cacheDir: String?
    public var jobs: Int?
    public var clang: String?
    public var verbose: Bool
    public var statsJson: String?
    public var runtimeDir: String
    public var inputs: [String]
    public var inventory: BuildInventoryMode
    public var jdkHome: String?
    /// Where the classes of the JDK are read from.
    public var platformSource: PlatformSource = .auto
    public var admits: [String]
    public var defaultJDKAdmits: Bool
    public var reflection: ReflectionMode
    /// In inferred mode, unresolved reflection sites fail instead of falling back.
    public var reflectionStrict: Bool
    /// Directories with reachability metadata that the inputs do not have.
    public var reflectionConfig: [String] = []
    /// How resources of the inputs are retained and stored.
    public var resourceMode: ResourceMode = .compatible
    public var springAot: SpringAotMode = .disabled
    /// Whether `reflection` and `missingClasses` were chosen, so that a Spring
    /// application keeps them.
    public var reflectionGiven = false
    public var missingClassesGiven = false
    /// The application that starts from Spring's generated code, as resolved
    /// from `springAot`.
    var springAotApplication: String?
    public var optimization: OptimizationLevel
    /// Which compilation profile (`--dev`, `--release`, or the established default) runs.
    public var profile: CompilationProfile
    public var missingClasses: MissingClassesMode
    /// Whether Spring runs on the JVM to make classes; see `makeSpringClasses`.
    public var springClasses: Bool
    /// Whether the program records the methods that run.
    public var recordsCoverage: Bool
    /// Compile what the optimizer's IR covers through it. Without a choice
    /// (`--java-ir`, `--no-java-ir`), with `-O2` and not with `-O0`.
    public var javaIR: Bool
    /// Packages of the JDK that `--add-exports` and `--add-opens` name.
    public var sharedPackages: [SharedPackage]
    /// Methods to explain, as `java.util.HashMap.put`: which calls lead there.
    public var why: [String]
    /// Regenerate every module and fail if a reused object would differ.
    public var verifyModuleIndex: Bool
    /// Where to write the IR of the modules, to look at it.
    public var emitIR: String?
    /// Run reachability once incrementally and once from scratch; fail on any difference.
    public var verifyReachability: Bool
    /// Target triple for generated code (default: the host Clang target).
    public var targetTriple: String?
    /// Makes a library for Swift, whose archive is `output`, and no executable.
    public var swiftLibrary: SwiftLibrary?
    /// The directory with those classes, which is also the last input.
    var generatedInput: String?
    /// Internal milestone gate. Public reflection modes keep their existing behavior.
    var inferApplicationReflection = false

    public init(
        output: String, mainClass: String? = nil, libs: [String] = [],
        cacheDir: String? = nil, jobs: Int? = nil, clang: String? = nil,
        verbose: Bool = false, statsJson: String? = nil, runtimeDir: String,
        inputs: [String], inventory: BuildInventoryMode = .full,
        jdkHome: String? = nil, admits: [String] = [], defaultJDKAdmits: Bool = true,
        reflection: ReflectionMode = .minimal, reflectionStrict: Bool = false,
        optimization: OptimizationLevel = .none,
        missingClasses: MissingClassesMode = .error, springClasses: Bool = false,
        recordsCoverage: Bool = false, sharedPackages: [SharedPackage] = [], why: [String] = [], verifyModuleIndex: Bool = false, emitIR: String? = nil,
        verifyReachability: Bool = false,
        swiftLibrary: SwiftLibrary? = nil, javaIR: Bool? = nil,
        profile: CompilationProfile = .standard,
        packs: [String] = [], shadowLibs: [String] = [], targetTriple: String? = nil,
        resourceMode: ResourceMode = .compatible
    ) {
        self.resourceMode = resourceMode
        self.profile = profile
        self.sharedPackages = sharedPackages
        self.javaIR = javaIR ?? (optimization != .none)
        self.swiftLibrary = swiftLibrary
        self.targetTriple = targetTriple
        self.why = why
        self.recordsCoverage = recordsCoverage
        self.verifyModuleIndex = verifyModuleIndex
        self.emitIR = emitIR
        self.verifyReachability = verifyReachability
        self.output = output
        self.mainClass = mainClass
        self.libs = libs
        self.packs = packs
        self.shadowLibs = shadowLibs
        self.packProbeReport = nil
        self.cacheDir = cacheDir
        self.jobs = jobs
        self.clang = clang
        self.verbose = verbose
        self.statsJson = statsJson
        self.runtimeDir = runtimeDir
        self.inputs = inputs
        self.inventory = inventory
        self.jdkHome = jdkHome
        self.admits = admits
        self.defaultJDKAdmits = defaultJDKAdmits
        self.reflection = reflection
        self.reflectionStrict = reflectionStrict
        self.optimization = optimization
        self.missingClasses = missingClasses
        self.springClasses = springClasses
    }
}


/// Total order for method refs: Set iteration is hash-seed randomized per
/// process, so every sort over reachability results must break ties past the
/// class name or module bytes (and the cache keys over them) vary run to run.
func methodRefLess(_ a: MethodRef, _ b: MethodRef) -> Bool {
    if a.className != b.className { return a.className < b.className }
    if a.name != b.name { return a.name < b.name }
    return a.descriptor < b.descriptor
}

/// For each method with a problem, the calls that lead to it.
func printPaths(to diagnostics: [UnsupportedDiagnostic], foundIn: [MethodRef: MethodRef]) {
    printPaths(
        to: Set(diagnostics.map {
            MethodRef(className: $0.context.className, name: $0.context.methodName, descriptor: $0.context.descriptor)
        }), foundIn: foundIn)
}

/// The answers to `--why`, for a class, field or method.
func explain(
    _ names: [String], in reachability: ReachabilityResult, classes: [String: ClassFile] = [:]
) {
    let requirements = reachability.reflection
    for raw in names {
        let query = raw.trimmingCharacters(in: .whitespaces)
        let isMethodQuery = query.contains("(")
        let normalized = query.replacingOccurrences(of: ".", with: "/")
        let owners = Set(classes.keys).union(reachability.classes).union(reachability.namedClasses)
        let classMatch = !isMethodQuery && !query.contains("/") ? owners.filter {
            dotted($0) == query || $0 == query
        } : owners.filter { $0 == normalized || dotted($0) == query }

        // Field or method requirements: metadata-only retention.
        let matchingRequirements = requirements.filter { requirement, _ in
            switch requirement.target {
            case .type(let owner):
                return classMatch.contains(owner)
            case .field(let owner, let name, let descriptor):
                let names = [dotted(owner), owner]
                return query == requirement.target.identity
                    || names.contains { query == "\($0).\(name)" || query == "\($0).\(name):\(descriptor)" }
            case .method(let ref):
                return "\(dotted(ref.className)).\(ref.name)\(ref.descriptor)" == query
                    || "\(dotted(ref.className)).\(ref.name)" == query
                    || "\(ref.className).\(ref.name)\(ref.descriptor)" == query
                    || "\(dotted(ref.className)).\(ref.name)" == query && !isMethodQuery
            }
        }
        let explicitMethodQuery = isMethodQuery
        if !matchingRequirements.isEmpty {
            for requirement in matchingRequirements.keys.sorted(by: {
                ($0.target.identity, $0.capability.rawValue) < ($1.target.identity, $1.capability.rawValue)
            }) {
                let origins = matchingRequirements[requirement] ?? []
                print("spacebound: \(requirement.target.identity) is retained for \(requirement.capability.rawValue) reflection because of")
                for origin in origins.sorted(by: {
                    ($0.reason, $0.member?.className ?? "", $0.member?.name ?? "", $0.offset ?? -1)
                        < ($1.reason, $1.member?.className ?? "", $1.member?.name ?? "", $1.offset ?? -1)
                }) {
                    var parts = [origin.reason]
                    if let member = origin.member {
                        parts.append("\(dotted(member.className)).\(member.name)\(member.descriptor)")
                    }
                    if let offset = origin.offset { parts.append("offset \(offset)") }
                    if let parameter = origin.parameter { parts.append("parameter \(parameter)") }
                    if let property = origin.property { parts.append(property) }
                    if let source = origin.source { parts.append(source) }
                    print("    " + parts.joined(separator: " "))
                }
            }
        }

        // Methods in the reachable closure.
        let found = reachability.methods.filter {
            let owner = dotted($0.className)
            let full = "\(owner).\($0.name)\($0.descriptor)"
            if full == query || "\($0.className).\($0.name)\($0.descriptor)" == query { return true }
            if isMethodQuery { return false }
            return owner == query || "\(owner).\($0.name)" == query || $0.className == normalized
                || "\(owner).\($0.name)" == normalized
        }
        if !found.isEmpty {
            printPaths(to: found, foundIn: reachability.foundIn)
        }

        // Whole-class explanation: when the class itself is retained or
        // reachable, list its members and metadata-only facts.
        if classMatch.contains(where: { classes[$0] != nil || reachability.classes.contains($0) }) {
            for owner in classMatch.sorted() {
                let members = reachability.methods.filter { $0.className == owner }
                let isReachable = reachability.classes.contains(owner) || reachability.namedClasses.contains(owner)
                    || !members.isEmpty
                if isReachable {
                    print("spacebound: class \(dotted(owner)) is in the program"
                        + (members.isEmpty ? " (metadata only)" : " with \(members.count) reachable member(s)"))
                } else if let file = classes[owner] {
                    let inputMembers = file.methods.filter { $0.code != nil }.map { "\($0.name)\($0.descriptor)" }
                    print("spacebound: class \(dotted(owner)) has no member in the program"
                        + (inputMembers.isEmpty ? "" : "; input members not included: \(inputMembers.sorted().joined(separator: ", "))"))
                }
            }
        } else if matchingRequirements.isEmpty && found.isEmpty {
            if let file = classes.first(where: { dotted($0.key) == query || $0.key == normalized })?.value {
                let members = file.methods.filter { $0.code != nil }.map { "\($0.name)\($0.descriptor)" }
                print("spacebound: \(query) is an input class whose members are not included"
                    + (members.isEmpty ? "" : " (\(members.sorted().joined(separator: ", ")))"))
            } else {
                print("spacebound: \(query) is not in the program; no input provides it "
                    + "(add the jar that has it, or pass --missing-classes=runtime)")
            }
        }

        // A known member that exists in input bytecode but was omitted.
        if found.isEmpty && matchingRequirements.isEmpty && (query.contains(".") || query.contains("/"))
            && !classMatch.contains(where: { classes[$0] != nil })
        {
            let memberParts = query.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
            if memberParts.count == 2 {
                let ownerQuery = String(memberParts[0])
                let memberQuery = String(memberParts[1])
                for (owner, file) in classes.sorted(by: { $0.key < $1.key })
                where dotted(owner) == ownerQuery || owner == ownerQuery.replacingOccurrences(of: ".", with: "/") {
                    let declared = file.fields.contains {
                        memberQuery == $0.name || memberQuery.hasPrefix($0.name + ":")
                    } || file.methods.contains {
                        memberQuery == "\($0.name)\($0.descriptor)" || memberQuery == $0.name
                    }
                    if declared {
                        print("spacebound: \(query) exists in input class \(dotted(owner)) but is not included")
                    }
                }
            }
        }
    }
}

private func printPaths(to refs: Set<MethodRef>, foundIn: [MethodRef: MethodRef]) {
    for ref in refs.sorted(by: methodRefLess) {
        print("spacebound: \(ref.className).\(ref.name)\(ref.descriptor) is here because of")
        var next = foundIn[ref]
        if next == nil {
            print("    (entry point)")
        }
        while let caller = next {
            print("    \(caller.className).\(caller.name)\(caller.descriptor)")
            next = foundIn[caller]
        }
    }
}

/// Classes the runtime implements wholesale: layout, metadata, and every
/// method body. Reachability still loads them for hierarchy and vtable-slot
/// queries, but no body is ever scanned, analyzed, or emitted. Call sites
/// are codegen intrinsics or precise subset rejections.
func isRuntimeOwnedClass(_ name: String) -> Bool {
    name == "java/lang/Thread"
}

/// Static flag for an intrinsic check. Loaded methods use `ACC_STATIC`.
/// An unloaded owner is treated as static only when that is the sole
/// interpretation `isIntrinsic` accepts, which is how `Integer.valueOf`
/// and the other static runtime hooks are recognized on `--no-default-jdk`
/// app builds.
func reachableMethodIsStatic(_ ref: MethodRef, classes: [String: ClassFile]) -> Bool {
    if let classFile = classes[ref.className],
        let method = classFile.methods.first(where: { $0.name == ref.name && $0.descriptor == ref.descriptor })
    {
        return method.accessFlags & 0x0008 != 0
    }
    let asStatic = isIntrinsic(
        owner: ref.className, name: ref.name, descriptor: ref.descriptor, isStatic: true)
    let asInstance = isIntrinsic(
        owner: ref.className, name: ref.name, descriptor: ref.descriptor, isStatic: false)
    return asStatic && !asInstance
}


/// JVMS 4.4.7: a CONSTANT_Utf8 entry, and so a binary class name, holds at
/// most 65,535 bytes of Modified UTF-8. The parser enforces the constant-pool
/// bound; this catches names assembled or renamed after parsing.
private let longestClassName = 65_535

/// The name of the files that a class becomes on the way. Two classes can differ
/// in what these cannot show, as `a/b_C` and `a_b/C`, or `a/C` and `a/c` on a Mac,
/// and the name of a class can be longer than that of a file.
func temporaryName(for className: String) -> String {
    var start = className.replacingOccurrences(of: "/", with: "_").prefix(150)
    while start.utf8.count > 150 { start.removeLast() }
    var digest = SHA256.Digest()
    digest.update(className)
    return "\(start)-\(digest.finalize().prefix(16))"
}

/// What an object of a class is found by in the cache. Not "module": under that,
/// builds from before `temporaryName` can have kept the object of another class.
private func resolveJDKHomeForBuild(request: BuildRequest) throws -> String {
    guard let home = resolveJDKHome(explicit: request.jdkHome) else {
        throw BuildError.io(
            "need --jdk or JAVA_HOME (or java on PATH) to admit OpenJDK classes")
    }
    return home
}

/// Compile inputs to a native executable. A failed build leaves any existing
/// `-o` untouched; a successful build atomically replaces it after linking
/// and verification succeed.
///
/// With a cache directory, a build whose inputs, options and tools are those
/// of the last one to the same `-o` does nothing.
public func runBuild(_ request: BuildRequest) throws {
    try onCompilerStack { try build(request) }
}

private func build(_ request: BuildRequest) throws {
    BuildCancellation.shared.install()
    try BuildCancellation.shared.check()
    var request = request
    request.jobs = try effectiveJobs(request.jobs)
    let started = Date()
    if let library = request.swiftLibrary, !library.targets.isEmpty, request.targetTriple == nil {
        for target in library.targets {
            var slice = request
            slice.targetTriple = target
            try runBuild(slice)
        }
        let layout = SwiftPackageLayout(library, target: library.targets[0])
        try layout.combineAppleSlices()
        return
    }
    do {
        if request.inputs.isEmpty && request.libs.isEmpty {
            throw BuildError.noInputs
        }
        var protectedPackDirectories: [String] = []
        if !request.packs.isEmpty {
            let packCache = request.cacheDir ?? defaultCacheDirectory()
            var seenLibraries = Set(request.libs.map { contentDigest(of: $0) ?? $0 })
            for reference in request.packs {
                let resolved = try resolvePackReference(reference, cacheDir: packCache)
                protectedPackDirectories.append(resolved.directory)
                for lib in resolved.libraries {
                    let identity = contentDigest(of: lib) ?? lib
                    guard seenLibraries.insert(identity).inserted else { continue }
                    if !request.libs.contains(lib) { request.libs.append(lib) }
                    if !request.shadowLibs.contains(lib) { request.shadowLibs.append(lib) }
                }
                if let resources = resolved.resources, !request.inputs.contains(resources) {
                    request.inputs.append(resources)
                }
            }
        }
        BuildTrace.shared?.phase("toolchain")
        defer { BuildTrace.shared?.finish() }
        var toolchain = try probeBuildToolchain(explicitClangPath: request.clang, cacheDir: request.cacheDir)
        if let target = request.targetTriple { toolchain.targetTriple = target }
        if let library = request.swiftLibrary {
            if request.targetTriple == nil {
                toolchain.targetTriple = swiftLibraryTarget(toolchain.targetTriple)
            }
            let layout = SwiftPackageLayout(library, target: toolchain.targetTriple)
            try layout.checkDirectory()
            request.output = layout.directory.appendingPathComponent(layout.archive).path
        }
        if request.verbose {
            print("spacebound: clang version: \(toolchain.clangVersion) (\(toolchain.clang.path))")
        }
        try validateOutputPaths(request, packDirectories: protectedPackDirectories)
        if request.springClasses || !request.admits.isEmpty || request.defaultJDKAdmits {
            // Asking `java` for its home takes time, so do it once.
            request.jdkHome = resolveJDKHome(explicit: request.jdkHome)
        }
        let toolchainSeconds = Date().timeIntervalSince(started)
        if request.packProbeReport != nil {
            _ = try buildExecutable(
                request, toolchain: toolchain, started: started,
                toolchainSeconds: toolchainSeconds, fingerprintSeconds: 0)
            return
        }
        try BuildCancellation.shared.check()
        if request.swiftLibrary == nil { try resolveSpringAot(&request, warn: { writeStandardError($0 + "\n") }) }
        BuildTrace.shared?.phase("fingerprint")
        let fingerprintStarted = Date()
        let digests = DigestCache(
            cacheDir: request.cacheDir,
            key: ([request.runtimeDir] + request.inputs + request.libs).map(canonicalOutputPath))
        request.digests = digests
        defer { digests.save() }
        let wanted = request.cacheDir == nil ? nil : fingerprint(of: request, toolchain: toolchain, digests: digests)
        let fingerprintSeconds = Date().timeIntervalSince(fingerprintStarted)

        guard let cacheDir = request.cacheDir, let wanted else {
            let outcome = try buildExecutable(
                request, toolchain: toolchain, started: started,
                toolchainSeconds: toolchainSeconds, fingerprintSeconds: fingerprintSeconds)
            if let path = request.statsJson {
                try writeStatsFile(
                    updateBuildTimings(outcome.stats, total: Date().timeIntervalSince(started), fingerprintAfter: 0),
                    path: path)
            }
            return
        }
        let url = BuildRecord.url(cacheDir: cacheDir, output: request.output)
        // `--emit-ir` asks for the files, which only a build writes, and the
        // checks of the caches have nothing to check without one.
        let verifies = request.verifyModuleIndex || request.verifyReachability
            || ProcessInfo.processInfo.environment["SPACEBOUND_VERIFY_MODULE_INDEX"] != nil
        if request.emitIR == nil, !verifies, let record = BuildRecord.load(url), record.fingerprint == wanted,
            record.output == outputIdentity(request, toolchain: toolchain),
            let stats = try? record.repeatedStats(
                seconds: Date().timeIntervalSince(started),
                toolchainSeconds: toolchainSeconds, fingerprintSeconds: fingerprintSeconds)
        {
            for warning in record.warnings { writeStandardError(warning) }
            if let path = request.statsJson { try writeStatsFile(stats, path: path) }
            if request.verbose { print("spacebound: \(request.output) is up to date") }
            return
        }
        let outcome = try buildExecutable(
            request, toolchain: toolchain, started: started,
            toolchainSeconds: toolchainSeconds, fingerprintSeconds: fingerprintSeconds)
        // An input that changed during the build may or may not be in it.
        BuildTrace.shared?.phase("record")
        let recheckStarted = Date()
        let output = outputIdentity(request, toolchain: toolchain)
        let after = fingerprint(of: request, toolchain: toolchain, digests: digests)
        let fingerprintAfter = Date().timeIntervalSince(recheckStarted)
        if let output, after == wanted {
            // Without a record the next build only takes longer.
            try? BuildRecord(
                fingerprint: wanted, output: output, warnings: outcome.warnings, stats: outcome.stats
            ).save(url)
        }
        if let path = request.statsJson {
            try writeStatsFile(
                updateBuildTimings(outcome.stats, total: Date().timeIntervalSince(started),
                                   fingerprintAfter: fingerprintAfter), path: path)
        }
    } catch {
        // Keep the last successfully published output; linking only ever
        // replaces it atomically after a complete successful build.
        throw error
    }
}

private struct FileIdentityKey: Hashable {
    let device: dev_t
    let inode: ino_t
}

private func fileIdentityKey(atPath path: String) -> FileIdentityKey? {
    var info = stat()
    guard stat(path, &info) == 0 else { return nil }
    return FileIdentityKey(device: info.st_dev, inode: info.st_ino)
}

private func resolvedExistingPath(_ path: String) -> String {
    if let resolved = realpath(path, nil) {
        defer { free(resolved) }
        return String(cString: resolved)
    }
    return canonicalOutputPath(path)
}

/// Whether an existing file is a linked executable (Mach-O or ELF), as
/// opposed to a class file, jar or other input that `-o` must not replace.
private func looksLikeNativeExecutable(atPath path: String) -> Bool {
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
        !isDirectory.boolValue, let handle = FileHandle(forReadingAtPath: path)
    else { return false }
    defer { try? handle.close() }
    guard let head = try? handle.read(upToCount: 4), head.count == 4 else { return false }
    let bytes = [UInt8](head)
    let elf = bytes == [0x7f, 0x45, 0x4c, 0x46]
    // Thin Mach-O headers. Fat headers share their magic with Java class
    // files (0xCAFEBABE), so they are not treated as proof here.
    let machO = bytes == [0xce, 0xfa, 0xed, 0xfe] || bytes == [0xcf, 0xfa, 0xed, 0xfe]
        || bytes == [0xfe, 0xed, 0xfa, 0xce] || bytes == [0xfe, 0xed, 0xfa, 0xcf]
    return elf || machO
}

/// Whether an existing file is statistics that a build of Spacebound wrote.
private func looksLikeOwnStats(atPath path: String) -> Bool {
    guard let data = FileManager.default.contents(atPath: path),
        let stats = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return false }
    return stats["spacebound_version"] is String && stats["linked"] is Bool
}

/// Refuse to publish `-o` or `--stats-json` over an input file, library
/// metadata/archive, dependency pack or file in an input directory. Also
/// warn when `-o` is inside an input directory (it becomes a resource of the
/// next build).
func validateOutputPaths(_ request: BuildRequest, packDirectories: [String]) throws {
    let outputPath = request.output
    let statsPath = request.statsJson
    if !outputPath.isEmpty {
        let url = URL(fileURLWithPath: outputPath)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: outputPath, isDirectory: &isDir), isDir.boolValue {
            throw BuildError.usage("cannot publish \(outputPath): Is a directory")
        }
        let parent = url.deletingLastPathComponent().path
        var parentIsDir: ObjCBool = false
        let found = FileManager.default.fileExists(atPath: parent, isDirectory: &parentIsDir)
        // Linking a Swift package makes the folder of its archive.
        guard !found && request.swiftLibrary != nil
            || found && parentIsDir.boolValue && FileManager.default.isWritableFile(atPath: parent)
        else {
            throw BuildError.usage("cannot publish \(outputPath): directory \(parent) does not exist or is not writable")
        }
    }
    if let statsPath {
        let url = URL(fileURLWithPath: statsPath)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: statsPath, isDirectory: &isDir), isDir.boolValue {
            throw BuildError.usage("cannot write stats JSON to \(statsPath): Is a directory")
        }
        let parent = url.deletingLastPathComponent().path
        var parentIsDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: parent, isDirectory: &parentIsDir),
            parentIsDir.boolValue, FileManager.default.isWritableFile(atPath: parent)
        else {
            throw BuildError.usage("cannot write stats JSON to \(statsPath): directory \(parent) does not exist or is not writable")
        }
    }
    if let statsPath, !outputPath.isEmpty,
        resolvedExistingPath(statsPath) == resolvedExistingPath(outputPath)
    {
        throw BuildError.usage("--stats-json and -o name the same file: \(outputPath)")
    }
    let outputKey = fileIdentityKey(atPath: outputPath)
    let statsKey = statsPath.flatMap { fileIdentityKey(atPath: $0) }

    var files: [String] = []
    var directories: [(path: String, isInput: Bool)] = []
    var seen = Set<String>()
    func addPath(_ path: String, isInput: Bool) {
        guard !path.isEmpty else { return }
        let canonical = resolvedExistingPath(path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return }
        if isDirectory.boolValue {
            if seen.insert("d:" + canonical).inserted {
                directories.append((canonical, isInput))
            }
        } else if seen.insert("f:" + canonical).inserted {
            files.append(canonical)
        }
    }
    for input in request.inputs { addPath(input, isInput: true) }
    for lib in request.libs {
        addPath(lib, isInput: false)
        if let loaded = try? loadLibInfo(path: lib, target: nil) {
            addPath(loaded.archive, isInput: false)
        }
    }
    for lib in request.shadowLibs { addPath(lib, isInput: false) }
    for directory in packDirectories { addPath(directory, isInput: false) }

    let outputCanonical = resolvedExistingPath(outputPath)
    // A previous executable written inside an input directory is not a new
    // overwrite of an input; warn and let the build proceed.
    let outputInsideInput = directories.contains { directory in
        directory.isInput
            && (directory.path == "/" ? outputCanonical.hasPrefix("/")
                : outputCanonical.hasPrefix(directory.path + "/"))
    }
    let skipOwnOutput = outputKey != nil && outputInsideInput
        && looksLikeNativeExecutable(atPath: outputPath)
    // The same for the statistics of a previous build, unless the file is
    // named as an input itself.
    let statsCanonical = statsPath.map { resolvedExistingPath($0) } ?? ""
    let skipOwnStats = statsKey != nil && !files.contains(statsCanonical)
        && directories.contains { directory in
            directory.isInput
                && statsCanonical.hasPrefix(directory.path == "/" ? "/" : directory.path + "/")
        }
        && looksLikeOwnStats(atPath: statsCanonical)

    func checkConflict(_ path: String) throws {
        guard let key = fileIdentityKey(atPath: path) else { return }
        let canonical = resolvedExistingPath(path)
        if let outputKey, key == outputKey {
            if skipOwnOutput, canonical == outputCanonical { return }
            throw BuildError.usage(
                "refusing to overwrite input \(path) with -o \(outputPath)")
        }
        if let statsKey, key == statsKey {
            if skipOwnStats, canonical == statsCanonical { return }
            throw BuildError.usage(
                "refusing to overwrite input \(path) with --stats-json \(statsPath ?? "")")
        }
    }
    for file in files { try checkConflict(file) }
    for directory in directories {
        try checkConflict(directory.path)
        guard outputKey != nil || statsKey != nil,
            let enumerator = FileManager.default.enumerator(atPath: directory.path)
        else { continue }
        for case let name as String in enumerator {
            try checkConflict(directory.path + "/" + name)
        }
    }
    if outputInsideInput {
        for directory in directories where directory.isInput {
            let prefix = directory.path == "/" ? "/" : directory.path + "/"
            if outputCanonical.hasPrefix(prefix) {
                writeStandardError(
                    "spacebound: warning: -o \(outputPath) is inside input directory "
                        + "\(directory.path); the executable becomes a resource of the next build\n")
                break
            }
        }
    }
}

/// Keep the reported wall time honest: the final fingerprint can hash a
/// large application again, after compile/link. External wall time also
/// includes startup and writing this final stats file.
func updateBuildTimings(_ data: Data, total: Double, fingerprintAfter: Double) throws -> Data {
    guard var stats = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          var seconds = stats["seconds"] as? [String: Any] else {
        throw BuildError.io("cannot read build statistics")
    }
    seconds["fingerprint_after"] = fingerprintAfter
    seconds["total"] = total
    stats["seconds"] = seconds
    return try JSONSerialization.data(withJSONObject: stats, options: [.prettyPrinted, .sortedKeys])
}

private struct BuildOutcome {
    /// The contents of `--stats-json`.
    var stats: Data
    /// Those about the program, which are already printed.
    var warnings: [String]
}

private func writeStatsFile(_ stats: Data, path: String) throws {
    do {
        try stats.write(to: URL(fileURLWithPath: path), options: .atomic)
    } catch {
        throw BuildError.io("cannot write stats JSON to \(path): \(error.localizedDescription)")
    }
}

/// A lazy input class that failed to read or parse is an input error, not a
/// missing class. Surface it before codegen can turn it into an "unloaded
/// class" diagnostic or a runtime NoClassDefFoundError.
func throwInputLoadFailures(_ catalog: LazyClassCatalog?) throws {
    guard let failures = catalog?.loadFailures, !failures.isEmpty else { return }
    let messages = failures.values.sorted {
        ($0.binaryName, $0.location) < ($1.binaryName, $1.location)
    }.map(\.description)
    throw BuildError.io(messages.joined(separator: "\n"))
}

/// A class of the JDK that is there and failed to load is not a missing class.
func throwJDKLoadFailures(_ catalog: OnDemandJDKCatalog?) throws {
    guard let failures = catalog?.loadFailures, !failures.isEmpty else { return }
    throw BuildError.io(failures.joined(separator: "\n"))
}

/// Reachable application code may load a class that the image omits when the
/// name is computed at run time. Warn, without changing the build's roots.
private func computedClassNameWarning(_ sites: [ReflectionUnresolvedSite]) -> String? {
    guard !sites.isEmpty else { return nil }
    let shown = sites.prefix(10).map { site in
        let caller = "\(dotted(site.caller.className)).\(site.caller.name)\(site.caller.descriptor)"
        return "  \(caller) @\(site.offset): \(site.operation) computes the class name at run time"
    }
    let more = sites.count > 10 ? "\n  and \(sites.count - 10) more" : ""
    return "spacebound: warning: \(sites.count) reflection site(s) load a class by a computed name; "
        + "the class may be missing from the image. Use a constant name, or add reachability metadata "
        + "(--reflection-config).\n" + shown.joined(separator: "\n") + more + "\n"
}

/// The build succeeds without these classes, so say which code cannot work.
/// Associations of one entity that Hibernate loads lazily stand behind a proxy
/// class, which it would have to define while the program runs.
private func lazyAssociations(_ classes: [ClassFile]) -> [String] {
    var fields: [String] = []
    for file in classes {
        for field in file.fields {
            let annotations = (try? runtimeAnnotations(
                of: field.attributes, pool: file.pool, source: file.thisClass)) ?? []
            let lazy = annotations.contains { annotation in
                (annotation.type.hasSuffix("jakarta/persistence/ManyToOne")
                    || annotation.type.hasSuffix("jakarta/persistence/OneToOne"))
                    && annotation.members.contains {
                        if case .enumConst(_, "LAZY") = $0.value { return $0.name == "fetch" }
                        return false
                    }
            }
            if lazy { fields.append("\(file.thisClass.replacingOccurrences(of: "/", with: ".")).\(field.name)") }
        }
    }
    return fields
}

private func lazyProxyWarning(_ fields: [String]) -> String? {
    guard !fields.isEmpty else { return nil }
    let more = fields.count > 5 ? " and \(fields.count - 5) more" : ""
    return "spacebound: warning: Hibernate cannot make lazy proxies in a native program. Reading "
        + "\(fields.prefix(5).joined(separator: ", "))\(more) before it is loaded throws HibernateException; "
        + "fetch it with the query, or eagerly\n"
}

private func missingClassesWarning(_ names: Set<String>) -> String? {
    guard !names.isEmpty else { return nil }
    let shown = names.sorted().prefix(10).map(dotted).joined(separator: ", ")
    let more = names.count > 10 ? " and \(names.count - 10) more" : ""
    return "spacebound: warning: \(names.count) classes are not in the inputs; using them throws "
        + "NoClassDefFoundError: \(shown)\(more)\n"
}

@discardableResult
/// `compileExecutable`, with the jars read as the release of the JDK of the
/// build reads them.
private func buildExecutable(
    _ request: BuildRequest, toolchain report: ToolchainReport, started: Date,
    toolchainSeconds: Double, fingerprintSeconds: Double
) throws -> BuildOutcome {
    try ClassSource.$release.withValue(request.jdkHome.map { featureRelease(javaHome: $0) } ?? 21) {
        // Apart, so that the classes and analyses of the program are free before
        // the linker, which needs as much memory again, starts.
        let link = try compileExecutable(
            request, toolchain: report, started: started, toolchainSeconds: toolchainSeconds,
            fingerprintSeconds: fingerprintSeconds)
        return try link.run()
    }
}

private func compileExecutable(
    _ request: BuildRequest, toolchain report: ToolchainReport, started: Date,
    toolchainSeconds: Double, fingerprintSeconds: Double, springSeconds: Double = 0
) throws -> LinkStage {
    var springSeconds = springSeconds
    if request.springClasses {
        let generationStarted = Date()
        if let directory = try makeSpringClasses(request) {
            springSeconds += Date().timeIntervalSince(generationStarted)
            defer { try? FileManager.default.removeItem(at: directory) }
            var extended = request
            extended.springClasses = false
            extended.generatedInput = directory.appendingPathComponent("classes").path
            extended.inputs.append(extended.generatedInput!)
            return try compileExecutable(
                extended, toolchain: report, started: started, toolchainSeconds: toolchainSeconds,
                fingerprintSeconds: fingerprintSeconds, springSeconds: springSeconds)
        }
        springSeconds += Date().timeIntervalSince(generationStarted)
    }
    BuildTrace.shared?.phase("load")
    let loadStarted = Date()
    let jobs = max(1, request.jobs ?? ProcessInfo.processInfo.activeProcessorCount)
    let jobsEffective = jobs

    let clang = report.clang

    let objectCache: ObjectCache?
    if let cacheDir = request.cacheDir {
        do {
            objectCache = try ObjectCache(dir: cacheDir)
        } catch {
            throw BuildError.io("\(error)")
        }
    } else {
        objectCache = nil
    }

    // Load inputs (eager dirs, lazy jar indexes) plus library metadata.
    var universe = try prepareUniverse(
        inputs: request.inputs, libs: request.libs, verbose: request.verbose,
        target: report.targetTriple, generatedInput: request.generatedInput,
        shadowLibs: Set(request.shadowLibs))
    var resolvedAdmitNames: [String]
    let useDefaultJDK = request.defaultJDKAdmits
    if useDefaultJDK {
        resolvedAdmitNames = mergedBuildJDKAdmits(extra: request.admits)
    } else {
        var seen = Set<String>()
        resolvedAdmitNames = request.admits.map(binaryClassName).filter {
            !$0.isEmpty && seen.insert($0).inserted
        }
    }
    // A pack or library can supply some of the JDK classes; admit only those
    // it does not provide, and keep default JDK loading for everything else.
    resolvedAdmitNames.removeAll { universe.libNames.contains($0) }
    // Shells for late-loaded classes are expanded again after reachability
    // below; no platform keeps `--no-default-jdk` builds JDK-free.
    var jdkRelease: JDKRelease?
    var platform: (any PlatformModuleProvider)?
    if useDefaultJDK || !resolvedAdmitNames.isEmpty || request.springClasses {
        let javaHome = try resolveJDKHomeForBuild(request: request)
        if useDefaultJDK {
            let release = try readJDKRelease(javaHome: javaHome)
            try requireDefaultBuildJDK(release)
            jdkRelease = release
        }
        let opened = try openJDKPlatform(javaHome: javaHome, source: request.platformSource)
        platform = opened
        try requireMatchingSystem(try readJDKRelease(javaHome: javaHome), target: report.targetTriple)
        if request.verbose {
            print("spacebound: platform classes from \(opened.location(ofModule: "java.base"))")
        }
        if !resolvedAdmitNames.isEmpty {
            let admission = try admitJDKClasses(
                platform: platform, names: resolvedAdmitNames, into: &universe,
                requireDefaultJDK: useDefaultJDK, runtimeDir: request.runtimeDir)
            if let admission {
                jdkRelease = admission.release
                if request.verbose {
                    let version = admission.release.javaRuntimeVersion
                    print("spacebound: openjdk \(version.isEmpty ? admission.release.javaHome : version)")
                }
            }
        }
        if useDefaultJDK || !resolvedAdmitNames.isEmpty {
            try expandJDKHierarchyShells(platform: opened, runtimeDirectory: request.runtimeDir, into: &universe)
            for (name, classFile) in universe.app where name.hasPrefix("java/") || name.hasPrefix("jdk/") {
                universe.jdkPinned[name] = classFile
            }
        }
    }
    var workingClasses = universe.all
    let loadSeconds = Date().timeIntervalSince(loadStarted)

    let jdkCatalog = useDefaultJDK ? platform.map {
        OnDemandJDKCatalog(platform: $0, runtimeDirectory: request.runtimeDir)
    } : nil
    // The program starts at `main`, and a library at each exported member.
    var exports = ExportedAPI()
    var exportWarnings: [String] = []
    let mainBinaryName: String
    if let library = request.swiftLibrary {
        exports = try exportedAPI(
            library.exports, module: library.name,
            isMissing: { method, isStatic in
                try jdkCatalog.map { try isMissingInRuntime(method, isStatic: isStatic, catalog: $0) } ?? false
            }
        ) { name in
            if let file = try materializeMainClass(name, universe: &universe, workingClasses: &workingClasses),
                !isPlatformClassName(name)
            { return (file, true) }
            return try jdkCatalog?.outline(of: name).map { ($0, false) }
        }
        let first = exports.methods.first { $0.kind != .support && !isPlatformClassName($0.owner) } ?? exports.methods.first
        guard let first else { throw BuildError.io("--export: nothing there can be exported") }
        mainBinaryName = first.owner
        for bridge in exports.bridges { workingClasses[bridge.thisClass] = bridge }
        exportWarnings = exports.skipped.map { "spacebound: not exported: \($0)\n" }
        exportWarnings.forEach(writeStandardError)
    } else {
        mainBinaryName = try resolveMain(
            request: request, universe: &universe, workingClasses: &workingClasses)
    }
    let mainEntry = MethodRef(className: mainBinaryName, name: "main", descriptor: "([Ljava/lang/String;)V")
    let classLoads = Elapsed()
    var reachabilityPassSeconds: [Double] = []
    let loadClass: ClassLoadHook?
    let loadShell: ClassLoadHook?
    if universe.lazyCatalog != nil || jdkCatalog != nil {
        let inputCatalog = universe.lazyCatalog
        let libraryClassNames = universe.libNames
        loadClass = { name in
            if libraryClassNames.contains(name) { return nil }
            return try classLoads.measure { try inputCatalog?.load(binary: name) ?? jdkCatalog?.load(binary: name) }
        }
        // Hierarchy shells of the JDK are filled from java.base so a class
        // loaded on demand has its superclass chain before any recomputation.
        loadShell = { name in
            if libraryClassNames.contains(name) { return nil }
            guard name.hasPrefix("java/") || name.hasPrefix("jdk/") else { return nil }
            let started = Date()
            defer { classLoads.add(since: started) }
            guard let file = try jdkCatalog?.declaration(of: name) else { return nil }
            return withoutDeadBranches(file)
        }
    } else {
        loadClass = nil
        loadShell = nil
    }
    let resourceCatalog = universe.lazyCatalog
    lazy var serviceProviders = inputServiceProviders(request.inputs, catalog: resourceCatalog)
    let hasHostResolverProvider = !(serviceProviders["java/net/spi/InetAddressResolverProvider"] ?? []).isEmpty
    let verifyReachability = request.verifyReachability
        || ProcessInfo.processInfo.environment["SPACEBOUND_VERIFY_REACHABILITY"] != nil
    let reachCache = ReachabilityCache(
        cacheDir: request.cacheDir, request: request, toolchain: report,
        workingClasses: workingClasses, lazyCatalog: universe.lazyCatalog,
        jdkRelease: jdkRelease, hasHostResolverProvider: hasHostResolverProvider)
    BuildTrace.shared?.phase("reachability")
    let reachStarted = Date()
    let skipReflectBody = { (ref: MethodRef, _: MethodInfo) -> Bool in
        // A program that supplies an InetAddressResolverProvider runs the
        // JDK's ServiceLoader path for it.
        if hasHostResolverProvider, ref.className == "java/net/InetAddress", ref.name == "resolver" {
            return false
        }
        // Runtime-owned bodies never run, so scanning them would only
        // pull initializers and classes the image never needs.
        return isRuntimeOwnedClass(ref.className)
            || isHookedJDKBody(owner: ref.className, name: ref.name, descriptor: ref.descriptor)
    }
    var entries = request.swiftLibrary == nil ? [mainEntry]
        : exports.methods.map(\.callee) + exports.callbackRoots
    // The classes whose members reflection reaches, for `ReflectionMode.app`.
    var reflectedClasses = Set<String>()
    var requirements: ReflectionRequirements = [:]
    var applicationRoots = Set<MethodRef>()
    let applicationInference = request.reflection == .inferred || request.inferApplicationReflection
    func mainInputClassNames() throws -> Set<String> {
        var names = Set<String>()
        if let neighbors = universe.lazyCatalog?.neighbors(of: mainBinaryName) {
            names = Set(neighbors)
        } else {
            for input in request.inputs where names.isEmpty {
                names = Set(try ClassSource.neighbors(of: mainBinaryName, inInput: input) ?? [])
            }
        }
        if let generated = request.generatedInput {
            for file in try ClassSource.load(path: generated) {
                names.insert(try ClassFile.parse(file.data, source: file.name).thisClass)
            }
        }
        return names
    }
    let mainInputClasses = request.reflection == .full ? Set<String>() : try mainInputClassNames()
    if request.reflection == .app || request.reflection == .inferred {
        reflectedClasses = mainInputClasses
        for name in reflectedClasses.sorted() {
            guard let classFile = try workingClasses[name] ?? loadClass?(name) else { continue }
            workingClasses[name] = classFile
            if request.reflection == .app && !request.inferApplicationReflection {
                let roots = classFile.methods.filter { $0.code != nil }.map {
                    MethodRef(className: name, name: $0.name, descriptor: $0.descriptor)
                }
                applicationRoots.formUnion(roots)
                entries += roots
            }
        }
    }
    // Code of the main input is the application; its text may name classes
    // that a framework later loads by that name. Library text can do the
    // same only in a direct `Class.forName` call.
    let applicationClasses = reflectedClasses
    if request.reflection == .minimal && !request.reflectionConfig.isEmpty {
        throw BuildError.io("--reflection-config needs --reflection=app, inferred or full")
    }
    var ignoredMetadata: [String] = []
    var unsupportedMetadata: [String: Int] = [:]
    // Filled when all that is unsupported is known; the statistics are made after that.
    var metadataSummary = MetadataSummary(hints: [], unsupported: [:])
    let metadataHints = request.reflection == .minimal ? [] : try reachabilityHints(
        request.inputs, catalog: resourceCatalog, configuration: request.reflectionConfig,
        warn: {
            ignoredMetadata.append($0)
            writeStandardError($0 + "\n")
        },
        ignored: { unsupportedMetadata.merge($0, uniquingKeysWith: +) })
    let givenNames = Set(workingClasses.keys)
    lazy var inputNames = givenNames.union(resourceCatalog?.indexedBinaryNames() ?? [])
    if applicationInference {
        var analyzer = SpringReflection(
            names: inputNames, application: applicationClasses,
            load: { workingClasses[$0] ?? (try? resourceCatalog?.load(binary: $0)) ?? nil })
        requirements = analyzer.analyze(main: mainBinaryName)
        reflectedClasses.removeAll()
    }
    // Spring names factory and auto-configuration classes in resources, not
    // bytecode. Keep only the classes of the factories the framework reads,
    // and of auto-configurations whose classpath conditions can hold.
    lazy var springHints: [ReachabilityHint] = {
        guard request.reflection != .minimal else { return [] }
        return springReachabilityHints(
            inputs: request.inputs, catalog: resourceCatalog,
            provided: { inputNames.contains($0) || isPlatformClassName($0) },
            classFile: { name in
                if let loaded = workingClasses[name] { return loaded }
                return (try? resourceCatalog?.load(binary: name)) ?? nil
            })
    }()
    lazy var hints: [ReachabilityHint] = metadataHints + springHints
        + (request.reflection == .minimal ? [] : neighborHints(request.inputs, names: inputNames, catalog: resourceCatalog))
    func classesNamed(_ prefix: String) -> [String] { inputNames.filter { $0.hasPrefix(prefix) } }
    let inputs = request.inputs
    let reachSnapshot = reachCache.flatMap { cache -> ReachabilitySnapshot? in
        guard let cacheDir = request.cacheDir, let identities = cache.identities else { return nil }
        // A class of a directory is a file; one of a jar is in the index.
        return ReachabilitySnapshot(
            cacheDir: cacheDir, contextKey: cache.contextKey, program: [mainBinaryName],
            identities: identities, application: mainInputClasses, usage: objectCache
        ) { name in
            if let data = resourceCatalog?.bytes(of: name) { return data }
            return inputs.lazy.compactMap {
                try? Data(contentsOf: URL(fileURLWithPath: $0).appendingPathComponent(name + ".class"))
            }.first
        }
    }
    if let reachSnapshot, jobs > 1 {
        let inputCatalog = universe.lazyCatalog
        let libraryClassNames = universe.libNames
        reachSnapshot.prepare = { names in
            // As `loadClass` looks for them.
            let names = names.filter { !libraryClassNames.contains($0) }
            classLoads.measure {
                inputCatalog?.prepare(names, jobs: jobs)
                jdkCatalog?.prepare(names.filter { inputCatalog?.contains(binary: $0) != true }, jobs: jobs)
            }
        }
    }
    var expressions = ExpressionNames()
    var reachabilityPasses = 0
    var openTexts: OpenTexts = []
    let reachContinuation = ReachabilityContinuation()
    func findReachable() throws -> ReachabilityResult {
        func compute() -> ReachabilityResult {
            reachabilityPasses += 1
            let passStarted = Date()
            defer { reachabilityPassSeconds.append(Date().timeIntervalSince(passStarted)) }
            let result = computeProgramReachability(
                entries: entries, classes: &workingClasses,
                skipBody: skipReflectBody, loadClass: loadClass, loadShell: loadShell,
                openTexts: openTexts,
                keepsNamedConstructors: request.reflection == .app,
                namedTextClasses: request.reflection == .app ? applicationClasses : nil,
                sameArchive: resourceCatalog.map { catalog in { catalog.sameArchive($0, $1) } },
                expressions: expressions, hints: hints, requirements: requirements,
                inferReflection: applicationInference, inferenceClasses: applicationClasses,
                findServiceProviders: { serviceProviders }, findClasses: classesNamed,
                summaryStore: reachCache?.summaryStore, verifyIncremental: verifyReachability,
                continuation: reachContinuation, snapshot: reachSnapshot)
            openTexts = OpenTexts(result)
            return result
        }
        var reachability = compute()
        guard let platform else { return reachability }
        // Lazy jar ingest materializes reachable classes during
        // reachability, after the first shell expansion above. Expand again
        // over the discovered closure and re-run reachability so late-loaded
        // classes' JDK supers join the hierarchy before any resolution:
        // otherwise assignability walks stop at the first unloaded middle
        // and valid bytecode rejects (e.g. a `Properties` subclass passed as
        // a `Map`), or callees resolved while their owners were external
        // never join the closure and the link fails. Each round strictly
        // grows the class set, so this terminates; a no-op when no shells
        // are missing.
        var rounds = 0
        while rounds < 10 {
            rounds += 1
            syncUniverseAfterReachability(universe: &universe, classes: workingClasses)
            let appCount = universe.app.count
            try expandJDKHierarchyShells(
                platform: platform, runtimeDirectory: request.runtimeDir, into: &universe)
            if universe.app.count == appCount { break }
            for (name, classFile) in universe.app
            where name.hasPrefix("java/") || name.hasPrefix("jdk/")
            {
                universe.jdkPinned[name] = classFile
            }
            workingClasses = universe.all
            reachability = compute()
        }
        syncUniverseAfterReachability(universe: &universe, classes: workingClasses)
        return reachability
    }
    var reachability = try findReachable()
    var appliedReflectionFallback = false
    if request.reflection == .inferred {
        var unresolved = reachability.unresolvedReflection.sorted {
            ($0.caller.className, $0.caller.name, $0.caller.descriptor, $0.offset, $0.operation)
                < ($1.caller.className, $1.caller.name, $1.caller.descriptor, $1.offset, $1.operation)
        }
        if !unresolved.isEmpty {
            if request.reflectionStrict {
                if let path = request.statsJson {
                    let report: [String: Any] = [
                        "spacebound_version": Toolchain.version,
                        "reflection_mode": request.reflection.rawValue,
                        "reflection_strict": true,
                        "reflection_roots": Set(reachability.reflection.keys.map(\.target)).count,
                        "reflection_requirements": reflectionReport(reachability.reflection),
                        "reflection_unresolved": reflectionUnresolvedReport(reachability.unresolvedReflection),
                        "reflection_roots_by_reason": reflectionRootsByReason(reachability.reflection),
                        "linked": false,
                        "diagnostics": unresolved.count,
                    ]
                    if let data = try? JSONSerialization.data(
                        withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                    {
                        try? writeStatsFile(data, path: path)
                    }
                }
                throw BuildError.unresolvedReflection(unresolved)
            }
            if !appliedReflectionFallback {
                appliedReflectionFallback = true
                reflectedClasses.formUnion(applicationClasses)
                for name in applicationClasses.sorted() {
                    guard let classFile = try? workingClasses[name] ?? loadClass?(name) else { continue }
                    workingClasses[name] = classFile
                    for method in classFile.methods where method.code != nil {
                        let ref = MethodRef(className: name, name: method.name, descriptor: method.descriptor)
                        if applicationRoots.insert(ref).inserted { entries.append(ref) }
                    }
                }
                reachability = try findReachable()
                unresolved = reachability.unresolvedReflection.sorted {
                    ($0.caller.className, $0.caller.name, $0.caller.descriptor, $0.offset, $0.operation)
                        < ($1.caller.className, $1.caller.name, $1.caller.descriptor, $1.offset, $1.operation)
                }
            }
        }
    }
    try throwInputLoadFailures(resourceCatalog)
    try throwJDKLoadFailures(jdkCatalog)
    // The first search finds the classes whose annotations have expressions,
    // and the second one the methods of the JDK that these name.
    var requiredMethods: Set<MethodRef>?
    if let jdkCatalog, request.reflection != .minimal,
        reachability.classes.contains("org/springframework/expression/ExpressionParser")
    {
        expressions = expressionNames(
            inputs: request.inputs, classes: reachability.classes.sorted().compactMap { workingClasses[$0] },
            catalog: resourceCatalog)
        if !expressions.isEmpty {
            requiredMethods = reachability.methods
            reachability = try findReachable()
        }
    }
    let expressionReachableClasses = reachability.classes
    if let jdkCatalog, !expressions.isEmpty || !reachability.namedMembers.isEmpty {
        let calls = try callClasses(
            for: expressions, found: reachability.namedMembers,
            classes: workingClasses.filter { expressionReachableClasses.contains($0.key) }, catalog: jdkCatalog)
        for call in calls {
            workingClasses[call.thisClass] = call
            reflectedClasses.insert(call.thisClass)
            entries += call.methods.map {
                MethodRef(className: call.thisClass, name: $0.name, descriptor: $0.descriptor)
            }
        }
        if !calls.isEmpty {
            requiredMethods = requiredMethods ?? reachability.methods
            reachability = try findReachable()
        }
    }
    if let jdkCatalog, request.reflection != .minimal {
        var reflected = reachability.reflectedExternalMethods
        if request.reflection == .full {
            // The members that classes of the program inherit, such as the ones of an enum.
            let hierarchy = ClassHierarchy(classes: workingClasses)
            for name in workingClasses.keys where !isPlatformClassName(name) {
                for parent in hierarchy.superclassChain(of: name) where runtimeJDKClasses.contains(parent) {
                    let methods = try jdkCatalog.declaration(of: parent)?.methods ?? []
                    reflected[parent, default: []].formUnion(methods.map(\.name))
                }
            }
        }
        let calls = try runtimeReflectionCallClasses(
            for: Set(reflected.keys),
            reflectedMethods: reflected,
            catalog: jdkCatalog, existingClasses: workingClasses,
            reachableClasses: expressionReachableClasses, expressionFields: expressions.fields)
        for call in calls {
            workingClasses[call.thisClass] = call
            reflectedClasses.insert(call.thisClass)
            entries += call.methods.map {
                MethodRef(className: call.thisClass, name: $0.name, descriptor: $0.descriptor)
            }
        }
        if !calls.isEmpty { reachability = try findReachable() }
    }
    // Classes the JDK catalog supplied count as admitted, like the rest of
    // the JDK: full reflection must not root all of their methods.
    func pinOnDemandClasses() {
        guard jdkCatalog != nil else { return }
        syncUniverseAfterReachability(universe: &universe, classes: workingClasses)
        for (name, classFile) in universe.app where isPlatformClassName(name) {
            universe.jdkPinned[name] = classFile
        }
    }
    pinOnDemandClasses()
    let baseMethods = reachability.methods
    var reflectOmitted: [MethodRef] = []
    if request.reflection == .full {
        // Root every code-carrying method of every included class so
        // reflective discovery finds compiled bodies. Admitted JDK
        // classes, library classes, and runtime-owned classes keep
        // ordinary reachability. Classes are noted for metadata
        // emission but never initialized for being included.
        var extraEntries: [MethodRef] = []
        for (className, classFile) in workingClasses {
            guard !universe.libNames.contains(className),
                !isRuntimeOwnedClass(className),
                universe.jdkPinned[className] == nil
            else { continue }
            for method in classFile.methods where method.code != nil {
                let ref = MethodRef(
                    className: className, name: method.name,
                    descriptor: method.descriptor)
                if !baseMethods.contains(ref) {
                    extraEntries.append(ref)
                }
            }
        }
        // And the public methods that these classes inherit from the JDK.
        let hierarchy = ClassHierarchy(classes: workingClasses)
        let parents = Set(workingClasses.keys.lazy.filter { !isPlatformClassName($0) && !universe.libNames.contains($0) }
            .flatMap { hierarchy.superclassChain(of: $0) + hierarchy.orderedInterfaces(of: $0) })
        for parent in parents where isPlatformClassName(parent) && !isRuntimeOwnedClass(parent) {
            for method in workingClasses[parent]?.methods ?? []
            where method.code != nil && method.accessFlags & 0x0001 != 0 && method.name != "<init>" {
                let ref = MethodRef(className: parent, name: method.name, descriptor: method.descriptor)
                if !baseMethods.contains(ref) { extraEntries.append(ref) }
            }
        }
        extraEntries.sort(by: methodRefLess)
        reachabilityPasses += 1
        // With the first entries again, because a call in either part can
        // reach an object that the other one makes. So this finds all that
        // the first pass did.
        let extra = computeProgramReachability(
            entries: entries + extraEntries, classes: &workingClasses,
            skipBody: skipReflectBody, loadClass: loadClass, loadShell: loadShell,
            openTexts: openTexts,
            expressions: expressions, hints: hints, findServiceProviders: { serviceProviders },
            findClasses: classesNamed, summaryStore: reachCache?.summaryStore,
            verifyIncremental: verifyReachability)
        reachability = extra
        if let catalog = universe.lazyCatalog {
            try requireAllClasses(indexed: catalog.indexedBinaryNames()) {
                workingClasses[$0] != nil || universe.libNames.contains($0)
            }
        }
    }
    reflectedClasses.formUnion(reachability.namedClasses.union(reachability.setterClasses))
    reflectedClasses.formUnion(reachability.serviceProviders)
    reflectedClasses.formUnion(reachability.classesOfJDK)
    reflectedClasses.formUnion(reachability.namedPlatformInterfaces)
    reflectedClasses.formUnion(reachability.proxiedPlatformInterfaces)
    reflectedClasses.formUnion(reachability.copiedThrowables)
    syncUniverseAfterReachability(universe: &universe, classes: workingClasses)
    pinOnDemandClasses()
    // Precompiled library bodies are not scanned by this build's reachability,
    // so propagate the runtime features they used (generic reflection,
    // charset tables, resource lookup, dynamic proxies).
    if universe.libFeatures.readsGenerics { reachability.readsGenerics = true }
    if universe.libFeatures.convertsCharsets { reachability.convertsCharsets = true }
    if universe.libFeatures.findsOtherCharsets == true { reachability.findsOtherCharsets = true }
    if universe.libFeatures.findsResources { reachability.findsResources = true }
    if universe.libFeatures.makesProxies { reachability.makesProxies = true }
    // Admitted JDK classes with assert statements compile asserts as disabled
    // (`-ea` is never honored, matching the JVM default). Membership needs
    // no reachability condition: classes with no compiled bodies emit
    // metadata only (no asserts can fire), and a reached assert reads its
    // own `$assertionsDisabled`, whose field access already initializes the
    // owner, so the `<clinit>` joins the closure exactly when needed.
    var assertionsAsDisabled = Set<String>()
    if !universe.jdkPinned.isEmpty {
        for name in universe.jdkPinned.keys.sorted() {
            guard let classFile = universe.jdkPinned[name] else { continue }
            // The flag of an interface is in a class of its own.
            if classFile.accessFlags & 0x0200 != 0 { assertionsAsDisabled.insert(name) }
            guard
                classFile.fields.contains(where: { $0.name == "$assertionsDisabled" }),
                classFile.methods.contains(where: {
                    $0.name == "<clinit>" && $0.descriptor == "()V" && $0.code != nil
                })
            else { continue }
            assertionsAsDisabled.insert(name)
        }
    }
    // Without `-ea`, the JVM skips assert statements, and so does the image.
    // The subset of `--no-default-jdk` stays strict, except for AspectJ, a
    // library that Spring calls.
    assertionsAsDisabled.formUnion(universe.app.keys.filter { useDefaultJDK || $0.hasPrefix("org/aspectj/") })
    let classes = universe.app
    let allClasses = universe.all
    if let failure = reachCache?.store?.verificationFailure {
        throw BuildError.io(failure)
    }
    reachCache?.finish(loadedClasses: workingClasses, usage: objectCache)
    let reachSeconds = Date().timeIntervalSince(reachStarted)
    if reachability.methods.isEmpty {
        throw BuildError.noMainMethod(mainBinaryName)
    }
    if let probePath = request.packProbeReport {
        let deadInvokes = reachability.deadInvokes.map { dead -> [String: String] in
            [
                "caller": canonicalRoot(dead.caller),
                "owner": dead.owner,
                "name": dead.name,
                "descriptor": dead.descriptor,
                "conversion": dead.conversion,
            ]
        }.sorted {
            ($0["caller"] ?? "", $0["owner"] ?? "", $0["name"] ?? "", $0["descriptor"] ?? "")
                < ($1["caller"] ?? "", $1["owner"] ?? "", $1["name"] ?? "", $1["descriptor"] ?? "")
        }
        let report: [String: Any] = [
            "format": 1,
            "main_class": mainBinaryName,
            "methods": reachability.methods.sorted(by: methodRefLess).map(canonicalRoot),
            "classes": Set(workingClasses.keys).union(universe.all.keys).union(universe.jdkPinned.keys).sorted(),
            "reflected_classes": reflectedClasses.sorted(),
            "dead_invokes": deadInvokes,
            "features": [
                "reads_generics": reachability.readsGenerics,
                "converts_charsets": reachability.convertsCharsets,
                "finds_other_charsets": reachability.findsOtherCharsets,
                "finds_resources": reachability.findsResources,
                "makes_proxies": reachability.makesProxies,
            ],
        ]
        do {
            let data = try JSONSerialization.data(
                withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: URL(fileURLWithPath: probePath), options: .atomic)
        } catch {
            throw BuildError.io("cannot write pack probe report: \(error)")
        }
        return LinkStage(outcome: BuildOutcome(stats: Data("{}".utf8), warnings: []))
    }

    let makesPrintStreams = reachability.methods.contains(printStreamMethods[2])
    @Sendable func hasJDKVersion(_ name: String) -> Bool {
        allClasses[name] != nil && (name != printStreamClass || makesPrintStreams)
    }

    // A method handle or reflection can call this one by name, so its body is
    // compiled even though direct calls are hooks.
    @Sendable func compilesIntrinsicBody(_ ref: MethodRef) -> Bool {
        ref.className == "java/lang/Thread" && ref.name == "isVirtual"
    }

    // Every reachable method needs a loaded implementation, except the
    // runtime intrinsics (handled by codegen directly) and library methods
    // (implemented in their archives; codegen diagnoses calls to methods
    // the library itself could not compile).
    var missing: [UnsupportedDiagnostic] = []
    BuildTrace.shared?.phase("classify-methods")
    // Sorted once: module bytes and the order of diagnostics follow it.
    let sortedMethods = reachability.methods.sorted(by: methodRefLess)
    let reached = reachedMethods(
        sortedMethods, classes: allClasses,
        skips: { isRuntimeOwnedClass($0.className) && !compilesIntrinsicBody($0) },
        hasJDKVersion: hasJDKVersion)
    for entry in reached where !entry.isIntrinsic {
        let ref = entry.ref
        if universe.libNames.contains(ref.className) {
            if universe.libProvided[ref] != nil {
                continue
            }
            let where_ =
                universe.libProvided.keys.contains { $0.className == ref.className }
                ? "its archive" : "any linked archive"
            missing.append(UnsupportedDiagnostic(
                context: MethodContext(
                    className: ref.className, methodName: ref.name,
                    descriptor: ref.descriptor),
                offset: nil,
                message:
                    "no implementation: \(dotted(ref.className)).\(ref.name)\(ref.descriptor) "
                    + "was not compiled into \(where_); add a --root covering it and rebuild the library"
            ))
            continue
        }
        guard let classFile = universe.all[ref.className] else {
            missing.append(UnsupportedDiagnostic(
                context: MethodContext(className: ref.className, methodName: ref.name, descriptor: ref.descriptor),
                offset: nil, message: "no implementation: class is not loaded"))
            continue
        }
        guard let place = entry.place, classFile.methods[place].code != nil else {
            missing.append(UnsupportedDiagnostic(
                context: MethodContext(className: ref.className, methodName: ref.name, descriptor: ref.descriptor),
                offset: nil, message: "no implementation to compile (abstract or native?)"))
            continue
        }
    }

    // Verify every reachable method, collecting every diagnostic.
    let hierarchy = universe.hierarchy
    var analyses: [MethodRef: MethodAnalysis] = [:]
    var diagnostics: [UnsupportedDiagnostic] = []
    var unsupported = Set<MethodRef>()
    BuildTrace.shared?.phase("analyze")
    let analyzeStarted = Date()
    // A hooked method whose body is compiled all the same.
    @Sendable func compilesBody(_ entry: ReachedMethod) -> Bool {
        !entry.isIntrinsic || compilesIntrinsicBody(entry.ref)
            || hasHostResolverProvider && entry.ref.className == "java/net/InetAddress"
                && entry.ref.name == "resolver"
    }
    let attempts = try parallelMap(items: reached, width: jobs) {
        entry -> Result<MethodAnalysis, UnsupportedDiagnostic>? in
        guard compilesBody(entry), let place = entry.place, let classFile = allClasses[entry.ref.className],
            classFile.methods[place].code != nil
        else {
            return nil // Reported as missing above.
        }
        do {
            return .success(
                try analyzeMethod(classFile, classFile.methods[place], hierarchy: hierarchy, keepingFrames: false))
        } catch let error as UnsupportedDiagnostic {
            return .failure(error)
        }
    }
    for (entry, attempt) in zip(reached, attempts) {
        let ref = entry.ref
        switch attempt {
        case .success(let analysis): analyses[ref] = analysis
        case .failure(let error):
            // Full-mode reflect-only members stay omitted instead of
            // failing the build; invoking them traps loudly.
            if requiredMethods?.contains(ref) == false {
                unsupported.insert(ref)
            } else if baseMethods.contains(ref) {
                diagnostics.append(error)
            } else {
                reflectOmitted.append(ref)
            }
        case nil: break
        }
    }
    // Record this before the analysis dictionary is released after codegen.
    let methodsAnalyzed = analyses.count
    var layoutSeconds = 0.0
    var layoutCacheHit = false
    var layoutKeyTiming = 0.0
    var layoutLookupTiming = 0.0
    var layoutComputeTiming = 0.0
    var layoutDataTiming = 0.0
    var resourceSeconds = 0.0
    var irBytesGenerated = 0
    var metadataModules = 0
    var irCacheHits = 0
    var reflectionMetadataBytes = 0
    var methodsEmitted = 0
    var methodsViaJavaIR = 0
    var javaIRFallbacks = 0
    var crossClassInlines = 0
    var javaIRSummaries: [String: Any] = [:]
    var stackObjectsSeconds = 0.0
    var stackObjectsPlaced = 0
    var stackObjectsMethods = 0
    var moduleIndexSeconds = 0.0
    var moduleIndexMetrics = ModuleIndexMetrics()
    var moduleIndexStore = (bytes: 0, seconds: 0.0)
    var moduleGenerationSeconds = 0.0
    var backendIRModules = 0
    var backendPipelineEnabled = false
    var backendCompileSeconds = 0.0
    var llvmParseSeconds = 0.0
    var llvmOptimizeSeconds = 0.0
    var llvmEmitSeconds = 0.0
    var lineTableSeconds = 0.0
    var cacheStoreSeconds = 0.0
    var backendClangProcesses = 0
    var pipelineOverlapSeconds = 0.0
    var backendSpanSeconds = 0.0
    var modulesReused = 0
    var modulesRegenerated = 0
    var clangSupportSeconds = 0.0
    var backendModulesSumSeconds = 0.0
    var moduleIndexHits = 0
    var moduleIndexMisses = 0
    var moduleLayers: [String: [String: Int]] = [:]
    var cacheContextChanges: [String] = []
    var objectHits = 0
    var objectMisses = 0
    var supportObjectMisses = 0
    var runtimeUnits = 0
    var runtimeMisses = 0
    var runtimeUnitSeconds: [String: Double] = [:]
    var missReasonCounts: [String: Int] = [:]
    var missFacts: [String: String] = [:]
    var resourcesBytes = 0
    var resourceReport = ResourceSelectionReport()
    var objectsCompiled = 0
    var changedModules: [String] = []
    let analyzeSeconds = Date().timeIntervalSince(analyzeStarted)
    let inputBytes = totalInputBytes(request.inputs)
    // What only expressions and names reach never fails the build.
    for diagnostic in missing {
        let context = diagnostic.context
        let ref = MethodRef(
            className: context.className, name: context.methodName, descriptor: context.descriptor)
        if requiredMethods?.contains(ref) == false { unsupported.insert(ref) } else { diagnostics.append(diagnostic) }
    }

    // Stats are written on every exit (best-effort when failing): at
    // full-jar scale the load/reach/analyze timings of a rejected build
    // are themselves the deliverable.
    var codegenModulesAttempted = 0
    var codegenStoppedEarly = false

    let inferredRequirements = reachability.reflection.filter { _, origins in
        origins.contains { $0.reason != "reflection metadata" }
    }
    let metadataOnlyTargets = Set(reachability.reflection.compactMap { requirement, origins -> ReflectionTarget? in
        origins.contains { $0.reason != "reflection metadata" } ? nil : requirement.target
    })
    let allRequirements = reachability.reflection
    func makeStats(
        linked: Bool, diagnosticCount: Int, classCount: Int, clangInvocations: Int,
        cacheHits: Int = 0, cacheMisses: Int = 0,
        codegenSeconds: Double, clangSeconds: Double, linkSeconds: Double,
        linkSkipped: Bool = false, jdkClasses: [String] = [],
        modulesAttempted: Int? = nil, stoppedEarly: Bool? = nil
    ) -> [String: Any] {
        var outputSize = 0
        if linked, request.swiftLibrary == nil,
            let attributes = try? FileManager.default.attributesOfItem(atPath: request.output),
            let size = attributes[.size] as? NSNumber
        {
            outputSize = size.intValue
        }
        let stats: [String: Any] = [
            "cache": [
                "dir": request.cacheDir ?? NSNull(),
                "hits": cacheHits,
                "misses": cacheMisses,
            ] as [String: Any],
            "spacebound_version": Toolchain.version,
            "runtime_abi_version": Toolchain.runtimeABIVersion,
            "clang": clang.path,
            "clang_explicit": clang.fromExplicitFlag,
            "target": report.targetTriple,
            "profile": request.profile.rawValue,
            "opt_level": request.optimization.rawValue,
            "jobs_effective": jobsEffective,
            "methods_via_java_ir": methodsViaJavaIR,
            "java_ir_fallbacks": javaIRFallbacks,
            // Methods of other classes that modules were given to inline.
            "cross_class_inlines": crossClassInlines,
            "java_ir_summaries": javaIRSummaries,
            "output": request.output,
            "main_class": dotted(mainBinaryName),
            "classes_loaded": universe.indexedClassCount ?? universe.all.count,
            "classes_parsed": universe.all.count,
            "libs": request.libs,
            "packs": request.packs,
            "classes": classCount,
            "classes_emitted": classCount,
            "methods_reachable": reachability.methods.count,
            "methods_emitted": methodsEmitted,
            "reflection_metadata_bytes": reflectionMetadataBytes,
            "reflection_roots": applicationInference
                ? Set(inferredRequirements.keys.map(\.target)).count : applicationRoots.count,
            "reflection_requirements": reflectionReport(inferredRequirements),
            "reflection_all_roots": Set(allRequirements.keys.map(\.target)).count,
            "reflection_metadata_targets": metadataOnlyTargets.count,
            "reachability_metadata": [
                "files": Set(metadataHints.compactMap(\.source)).sorted(),
                "ignored": ignoredMetadata,
                "requirements": metadataSummary.requirements,
                "unsupported": metadataSummary.unsupported,
            ] as [String: Any],
            "spring_aot": springAotReport(request, classes: reachability.classes),
            "reflection_application_methods": applicationRoots.map { ReflectionTarget.method($0).identity }.sorted(),
            "reflection_unresolved": reflectionUnresolvedReport(reachability.unresolvedReflection),
            "reflection_roots_by_reason": reflectionRootsByReason(allRequirements),
            "reflection_fallback_applied": appliedReflectionFallback,
            "reflection_fallback_roots": appliedReflectionFallback ? applicationRoots.count : 0,
            "methods_analyzed": methodsAnalyzed,
            "reachability_outer_passes": reachabilityPasses,
            "reachability_continuation_reuses": reachContinuation.extendedPasses,
            "reachability_continuation_rejects": reachContinuation.rejectedPasses,
            "reachability_summary_hits": reachCache?.store?.hits ?? 0,
            "reachability_summary_misses": reachCache?.store?.misses ?? 0,
            "reachability_summary_recorded": reachCache?.store?.recorded ?? 0,
            "reachability_summary_loaded": reachCache?.store?.priorCount ?? 0,
            "reachability_verified_passes": reachCache?.store?.verificationChecks ?? 0,
            "reachability_summary_load_seconds": reachCache?.store?.loadSeconds ?? 0,
            "reachability_summary_save_seconds": reachCache?.store?.saveSeconds ?? 0,
            "reachability_summary_delta_writes": reachCache?.store?.deltaWrites ?? 0,
            "reachability_summary_full_writes": reachCache?.store?.fullWrites ?? 0,
            "reachability_summary_delta_rewrites": reachCache?.store?.deltaRewrites ?? 0,
            "reachability_summary_full_compactions": reachCache?.store?.fullCompactions ?? 0,
            "reachability_summary_decode_seconds": reachCache?.store?.decodeSeconds ?? 0,
            "reachability_summary_replay_seconds": reachCache?.store?.replaySeconds ?? 0,
            "reachability_summary_scan_seconds": reachCache?.store?.scanSeconds ?? 0,
            "reachability_summary_scan_calls": reachCache?.store?.scanCount ?? 0,
            "reachability_summary_drain_seconds": reachCache?.store?.drainSeconds ?? 0,
            "reachability_class_load_seconds": classLoads.seconds,
            "reachability_format_seconds": reachCache?.store?.formatSeconds ?? 0,
            "reachability_pass_seconds": reachabilityPassSeconds,
            "module_index_read_seconds": moduleIndexMetrics.readSeconds,
            "module_index_checksum_sum_seconds": moduleIndexMetrics.checksumSumSeconds,
            "module_index_parse_sum_seconds": moduleIndexMetrics.parseSumSeconds,
            "module_index_merge_seconds": moduleIndexMetrics.mergeSeconds,
            "module_index_check_seconds": moduleIndexMetrics.checkSeconds,
            "module_index_answer_seconds": moduleIndexMetrics.answerSeconds,
            "module_index_store_seconds": moduleIndexStore.seconds,
            "module_index_bytes_read": moduleIndexMetrics.bytesRead,
            "module_index_bytes_written": moduleIndexStore.bytes,
            "module_index_facts_recorded": moduleIndexMetrics.factsRecorded,
            "module_index_facts_answered": moduleIndexMetrics.factsAnswered,
            "module_index_facts_changed": moduleIndexMetrics.factsChanged,
            "reachability_summary_start_seconds": reachCache?.store?.startSeconds ?? 0,
            "metadata_modules": metadataModules,
            "ir_bytes_generated": irBytesGenerated,
            "ir_cache_hits": irCacheHits,
            "modules_reused": modulesReused,
            "modules_regenerated": modulesRegenerated,
            "changed_modules": changedModules,
            "objects_compiled": objectsCompiled,
            "runtime_units": runtimeUnits,
            "runtime_unit_seconds": runtimeUnitSeconds,
            "module_miss_reasons": missReasonCounts,
            "module_miss_facts": missFacts,
            "module_layers": moduleLayers,
            "module_cache_context_changes": cacheContextChanges,
            "stack_objects_placed": stackObjectsPlaced,
            "stack_objects_methods": stackObjectsMethods,
            "input_bytes": inputBytes,
            "resource_mode": request.resourceMode.rawValue,
            "resources_bytes": resourcesBytes,
            "resources": resourceReport.jsonObject(),
            "cache_layers": [
                "module_index": ["hits": moduleIndexHits, "misses": moduleIndexMisses],
                "object": ["hits": objectHits, "misses": objectMisses],
                "runtime": ["hits": runtimeUnits - runtimeMisses, "misses": runtimeMisses],
                "reachability": [
                    "hits": reachCache?.store?.hits ?? 0,
                    "misses": reachCache?.store?.misses ?? 0,
                ],
                "link": ["skipped": linkSkipped],
                "build_record": ["hit": false],
            ] as [String: Any],
            "output_bytes": outputSize,
            "peak_rss_bytes": peakResidentSetBytes(),
            "reflect_omitted": reflectOmitted.sorted(by: methodRefLess).map {
                "\(dotted($0.className)).\($0.name)\($0.descriptor)"
            },
            "external_classes": reachability.externalClasses.count,
            "dynamic_sites": reachability.dynamicSites.count,
            "clang_invocations": clangInvocations,
            "backend": "llvm",
            "llvm_version": llvmVersion,
            "backend_pipeline_enabled": backendPipelineEnabled,
            "ir_modules": backendIRModules,
            "backend_compile_sum_seconds": backendCompileSeconds,
            "llvm_parse_sum_seconds": llvmParseSeconds,
            "llvm_optimize_sum_seconds": llvmOptimizeSeconds,
            "llvm_emit_sum_seconds": llvmEmitSeconds,
            "line_table_sum_seconds": lineTableSeconds,
            "cache_store_sum_seconds": cacheStoreSeconds,
            "clang_processes": backendClangProcesses,
            "pipeline_overlap_seconds": pipelineOverlapSeconds,
            "backend_span_seconds": backendSpanSeconds,
            "linked": linked,
            "link_skipped": linkSkipped,
            "jdk_classes_compiled": jdkClasses,
            "diagnostics": diagnosticCount,
            "inventory": request.inventory.rawValue,
            "codegen_modules_attempted": modulesAttempted ?? codegenModulesAttempted,
            "codegen_stopped_early": stoppedEarly ?? codegenStoppedEarly,
            "seconds": [
                "toolchain": toolchainSeconds,
                "fingerprint_before": fingerprintSeconds,
                "spring_classes": springSeconds,
                "load": loadSeconds,
                "reachability": reachSeconds,
                "analyze": analyzeSeconds,
                "codegen": codegenSeconds,
                // Shared sub-phases of codegen; module_generation includes
                // LLVM IR emission and module-index/object-cache lookups.
                "layout": layoutSeconds,
                "layout_cache_hit": layoutCacheHit,
                "layout_key_seconds": layoutKeyTiming,
                "layout_lookup_seconds": layoutLookupTiming,
                "layout_compute_seconds": layoutComputeTiming,
                "layout_data_seconds": layoutDataTiming,
                "stack_objects": stackObjectsSeconds,
                "module_index": moduleIndexSeconds,
                "module_generation": moduleGenerationSeconds,
                "resources_and_launcher": resourceSeconds,
                "clang": clangSeconds,
                // Summed task durations inside the parallel Clang stage; these
                // can exceed the wall-clock `clang` time.
                "clang_support_sum": clangSupportSeconds,
                "backend_modules_sum": backendModulesSumSeconds,
                "pipeline_overlap": pipelineOverlapSeconds,
                "link": linkSeconds,
                "total": Date().timeIntervalSince(started),
            ],
        ]
        return stats
    }

    try throwInputLoadFailures(resourceCatalog)
    try throwJDKLoadFailures(jdkCatalog)
    // A later build takes the results without loading what failed here.
    reachSnapshot?.save()
    explain(request.why, in: reachability, classes: allClasses)
    if !diagnostics.isEmpty {
        if let path = request.statsJson {
            try? writeStatsFile(
                statsData(makeStats(
                    linked: false, diagnosticCount: diagnostics.count, classCount: 0, clangInvocations: 0,
                    codegenSeconds: 0, clangSeconds: 0, linkSeconds: 0), reachability: reachSnapshot),
                path: path)
        }
        if request.verbose { printPaths(to: diagnostics, foundIn: reachability.foundIn) }
        throw BuildError.diagnostics(diagnostics.sorted { $0.description < $1.description })
    }

    // Codegen: one LLVM module per class with reachable methods. Sorted
    // refs keep module bytes deterministic across runs (cache keys depend
    // on it).
    BuildTrace.shared?.phase("group-by-class")
    let codegenStarted = Date()
    var byClass: [String: [(method: MethodInfo, analysis: MethodAnalysis)]] = [:]
    for entry in reached where compilesBody(entry) {
        // Only what has an analysis has a declaration with code.
        guard let place = entry.place, let analysis = analyses[entry.ref],
            let classFile = allClasses[entry.ref.className]
        else { continue }
        byClass[entry.ref.className, default: []].append((classFile.methods[place], analysis))
    }
  let handlerInvoke = ("invoke", "(Ljava/lang/Object;Ljava/lang/reflect/Method;[Ljava/lang/Object;)Ljava/lang/Object;")
    for className in byClass.keys {
        guard let classFile = allClasses[className],
            let method = classFile.methods.first(where: {
                $0.name == handlerInvoke.0 && $0.descriptor == handlerInvoke.1 && $0.code != nil
            }),
            !byClass[className]!.contains(where: { $0.method.name == handlerInvoke.0 })
        else { continue }
        let analysis = try analyzeMethod(classFile, method, hierarchy: hierarchy, keepingFrames: false)
        byClass[className, default: []].append((method, analysis))
    }
    // Library classes with a `<clinit>` need guard calls too; their guard
    // definitions live in the archives.
    let appClinits = Set(classes.values.filter { classFile in
        classFile.methods.contains { $0.name == "<clinit>" && $0.descriptor == "()V" }
    }.map(\.thisClass))
    let libClinits = universe.libNames.filter { name in
        universe.all[name]?.methods.contains { $0.name == "<clinit>" && $0.descriptor == "()V" } ?? false
    }
    let clinits = appClinits.union(libClinits)
    var compiledMethods = Set<MethodRef>()
    for (className, methods) in byClass {
        for entry in methods {
            compiledMethods.insert(MethodRef(
                className: className, name: entry.method.name, descriptor: entry.method.descriptor))
        }
    }
    var unsupportedMethods: [String: [MethodInfo]] = [:]
    for ref in unsupported.sorted(by: methodRefLess) {
        guard let method = allClasses[ref.className]?.methods.first(where: {
            $0.name == ref.name && $0.descriptor == ref.descriptor
        }) else { continue }
        unsupportedMethods[ref.className, default: []].append(method)
        compiledMethods.insert(ref)
    }
    BuildTrace.shared?.phase("warnings-and-missing-classes")
    var warnings = exportWarnings
    var reflectionWarnings = [request.reflection.experimentalWarning]
    if request.reflection == .inferred {
        reflectionWarnings.append(droppedAnnotationsWarning(mainInputClasses.sorted().compactMap {
            reachability.classes.contains($0) && !reflectedClasses.contains($0) ? workingClasses[$0] : nil
        }))
    }
    for warning in reflectionWarnings.compactMap({ $0 }) {
        writeStandardError(warning)
        warnings.append(warning)
    }
    if request.reflection != .full {
        let sites = computedClassNameReflectionSites(
            methods: sortedMethods,
            classes: allClasses, applicationClasses: mainInputClasses,
            load: { name in
                if let loaded = workingClasses[name] { return loaded }
                return (try? resourceCatalog?.load(binary: name)) ?? nil
            })
        if let warning = computedClassNameWarning(sites) {
            writeStandardError(warning)
            warnings.append(warning)
        }
    }
    if let jdkCatalog {
        let absent = reachability.externalClasses.sorted().compactMap { name in
            jdkCatalog.absentModule(of: name).map { (name, $0) }
        }
        for (name, module) in absent.prefix(10) {
            let warning = "spacebound: warning: \(name.replacingOccurrences(of: "/", with: ".")) is in module "
                + "\(module), which the JDK at \(jdkCatalog.platform.javaHome) does not have\n"
            writeStandardError(warning)
            warnings.append(warning)
        }
    }
    var missingClasses = MissingClasses.none
    if request.missingClasses == .runtime {
        let inputCatalog = universe.lazyCatalog
        missingClasses = MissingClasses(
            hierarchy: hierarchy,
            provided: { inputCatalog?.contains(binary: $0) == true },
            platformMissing: { name in
                if jdkCatalog?.isOutsideModules(name) == true { return true }
                // A JVM of this JDK would not find it either.
                if jdkCatalog?.absentModule(of: name) != nil { return true }
                guard isOptionalPlatformClass(name), !isRuntimeJDKClass(name) else { return false }
                return jdkCatalog?.canProvide(binary: name) == false
            },
            permitsMissingMethods: true)
        if let warning = missingClassesWarning(reachability.externalClasses.filter({
            !$0.hasPrefix("[") && missingClasses.cause(ofLoading: $0) == $0
        })) {
            writeStandardError(warning)
            warnings.append(warning)
        }
    }
    let lazy = reachability.classes.contains("org/hibernate/Hibernate")
        ? lazyAssociations(reachability.classes.sorted().compactMap { workingClasses[$0] }) : []
    if let warning = lazyProxyWarning(lazy) {
        writeStandardError(warning)
        warnings.append(warning)
    }
    if !lazy.isEmpty { unsupportedMetadata["lazy associations"] = lazy.count }
    metadataSummary = MetadataSummary(hints: metadataHints, unsupported: unsupportedMetadata)
    if request.springAotApplication != nil {
        writeStandardError(metadataSummary.line)
        warnings.append(metadataSummary.line)
    }
    BuildTrace.shared?.phase("layout")
    let layoutStarted = Date()
    var layoutParts: [String] = [
        Toolchain.version, String(Toolchain.runtimeABIVersion), report.targetTriple,
        request.jdkHome ?? "", jdkRelease?.javaRuntimeVersion ?? "",
        jdkRelease?.javaVersion ?? "", jdkRelease?.implementor ?? "",
        jdkRelease?.osArch ?? "", jdkRelease?.osName ?? "",
        String(jdkCatalog != nil),
    ]
    if let home = request.jdkHome {
        layoutParts += platformKeyParts(javaHome: home, source: request.platformSource, digests: request.digests)
    }
    let layoutKey = LayoutCache.key(
        compiler: compilerDigest(request.digests) ?? "", classes: universe.all, reserved: universe.reserved, libraries: universe.libNames,
        pinnedNumbers: universe.libraryVtableNumbers, extraParts: layoutParts, cacheDir: request.cacheDir,
        usage: objectCache)
    let layoutKeySeconds = Date().timeIntervalSince(layoutStarted)
    let layoutStartedLookup = Date()
    let cachedLayout = LayoutCache.load(cacheDir: request.cacheDir, key: layoutKey)
    let layoutLookupSeconds = Date().timeIntervalSince(layoutStartedLookup)
    var layoutComputeSeconds = 0.0
    let layoutData: LayoutCacheData
    if let cachedLayout {
        layoutData = cachedLayout
    } else {
        let computeStarted = Date()
        let slots = vtableSlots(classes: universe.all, reserved: universe.reserved, libraries: universe.libNames)
        try checkLibrarySlotLayout(universe.librarySlotTables, slots: slots)
        let hasLibraryNumbers = !universe.libraryVtableNumbers.isEmpty
        let sharedSlots = (jdkCatalog != nil || hasLibraryNumbers)
            ? sharedVtableNumbers(
                slots: slots, hierarchy: hierarchy, reservedCount: universe.reserved.count,
                pinnedNumbers: universe.libraryVtableNumbers)
            : nil
        layoutData = LayoutCacheData(
            slots: slots, sharedSlots: sharedSlots, enumClasses: enumClassNames(classes: universe.all))
        layoutComputeSeconds = Date().timeIntervalSince(computeStarted)
        LayoutCache.store(layoutData, cacheDir: request.cacheDir, key: layoutKey, usage: objectCache)
    }
    let slots = layoutData.slots
    try checkLibrarySlotLayout(universe.librarySlotTables, slots: slots)
    let sharedSlots = layoutData.sharedSlots
    let dataStarted = Date()
    let jdkData = try (jdkCatalog?.dataFiles(for: universe.all) ?? [:]).merging(
        packageVersions(of: universe.all, catalog: resourceCatalog), uniquingKeysWith: { data, _ in data })
    let layoutDataSeconds = Date().timeIntervalSince(dataStarted)
    var context = CodegenContext(
        hierarchy: hierarchy, clinits: clinits, targetTriple: report.targetTriple,
        vtableSlots: slots,
        sharedVtableNumbers: sharedSlots,
        libs: universe.libNames,
        uncompiledLibraryMethods: universe.libUncompiled,
        deadInvokes: reachability.deadInvokes,
        enumClasses: layoutData.enumClasses,
        compiledMethods: compiledMethods,
        hookedTargets: reachability.platformTargets.filter {
            // The runtime has `Thread` in C.
            $0.className == threadOwner || !compiledMethods.contains($0)
                && (isHookedJDKBody(owner: $0.className, name: $0.name, descriptor: $0.descriptor)
                || isIntrinsic(
                    owner: $0.className, name: $0.name, descriptor: $0.descriptor, isStatic: false, isLoaded: true))
        },
        requiredMethods: requiredMethods,
        assertionsAsDisabled: assertionsAsDisabled,
        admittedClasses: Set(universe.jdkPinned.keys),
        isReflected: { [reflectedClasses] in request.reflection == .full || reflectedClasses.contains($0) },
        expressionMethods: expressions.methods,
        expressionClasses: reachability.classesOfExpressions,
        makesProxies: reachability.makesProxies || !exports.callbackInterfaces.isEmpty,
        callbackInterfaces: exports.callbackInterfaces,
        missingClasses: missingClasses,
        jdkData: jdkData,
        recordsCoverage: request.recordsCoverage,
        hasHostResolverProvider: hasHostResolverProvider,
        reflectionTablesForReflectedOnly: request.reflection == .app || request.reflection == .inferred
            || request.inferApplicationReflection,
        usesJavaIR: request.javaIR,
        hidesInternalSymbols: request.swiftLibrary != nil)
    layoutSeconds = Date().timeIntervalSince(layoutStarted)
    layoutCacheHit = cachedLayout != nil
    layoutKeyTiming = layoutKeySeconds
    layoutLookupTiming = layoutLookupSeconds
    layoutComputeTiming = layoutComputeSeconds
    layoutDataTiming = layoutDataSeconds
    // A precompiled library has no code to look at.
    if request.profile.runsStackAllocationAnalysis, universe.libNames.isEmpty, !request.recordsCoverage {
        let stackStarted = Date()
        let names = byClass.keys.sorted()
        let methods = byClass
        let plain = context
        let uses = try parallelMap(items: names, width: jobs) { name in
            objectUses(allClasses[name]!, methods: methods[name] ?? [], context: plain)
        }
        context.stackObjects = StackObjects(uses, context: plain)
        stackObjectsSeconds = Date().timeIntervalSince(stackStarted)
        stackObjectsPlaced = context.stackObjects.placedObjectCount
        stackObjectsMethods = context.stackObjects.placedMethodCount
    }
    var codegenContext = context

    let scratch = try ScratchDirectory()
    defer { withExtendedLifetime(scratch) {} }
    let tempDir = scratch.url
    func failKeepingTemp(_ error: Error) throws -> Never {
        throw error
    }

    // Modules for classes with reachable methods, plus metadata-only
    // modules for their loaded superclasses (vtable/metadata links).
    // Library classes are dropped at the end: their registrations and
    // bodies live in the archives, and emitting them again would duplicate
    // symbols at link time.
    var moduleClasses = Set(byClass.keys).union(unsupportedMethods.keys)
    for className in moduleClasses {
        var current = hierarchy.superclassName(of: className)
        while let superName = current, allClasses[superName] != nil {
            moduleClasses.insert(superName)
            current = hierarchy.superclassName(of: superName)
        }
    }
    for name in allClasses.keys where hierarchy.isInterface(name) {
        moduleClasses.insert(name)
    }
    for name in reachability.classes.union(reachability.externalClasses)
        where allClasses[name] != nil
    {
        moduleClasses.insert(name)
    }
    moduleClasses.subtract(universe.libNames)
    let compiler = try ObjectCompiler(
        clang: clang.path, targetTriple: report.targetTriple, optimization: request.optimization,
        keyPrefix: objectKeyPrefix(report), cache: objectCache,
        codegenProfile: request.profile)
    let moduleNames = moduleClasses.filter { allClasses[$0] != nil }.sorted()
    // Nothing is optimized with the summaries yet, so they are only made to
    // be reported.
    let logsSummaries = ProcessInfo.processInfo.environment["SPACEBOUND_JAVA_IR_LOG"] != nil
    if request.javaIR, logsSummaries {
        let summariesStarted = Date()
        let summaries = methodSummaries(
            moduleNames.compactMap { name in byClass[name].map { (allClasses[name]!, $0) } },
            context: codegenContext)
        javaIRSummaries = summaryStats(summaries)
        javaIRSummaries["seconds"] = Date().timeIntervalSince(summariesStarted)
        if logsSummaries { writeStandardError(summaryLog(summaries)) }
    }
    if request.javaIR, request.optimization != .none, universe.libNames.isEmpty {
        (codegenContext.inlineBodies, codegenContext.entryChecked) = Inlining.bodies(
            moduleNames.compactMap { name in byClass[name].map { (allClasses[name]!, $0) } },
            context: codegenContext)
    }
    let inliningContext = codegenContext
    BuildTrace.shared?.phase("module-index")
    let moduleIndexStarted = Date()
    let libraryDigests = request.libs.map { contentDigest(of: $0, digests: request.digests) ?? "" }
    let moduleIndex: ModuleObjectIndex? = (request.inventory == .full && request.generatedInput == nil)
        ? ModuleObjectIndex(
            cacheDir: request.cacheDir, compiler: compiler, codegen: codegenContext,
            modules: moduleNames.map { ($0, (byClass[$0] ?? []).map(\.method), unsupportedMethods[$0] ?? []) },
            isLibrary: request.swiftLibrary != nil,
            reflection: request.reflection, missingMode: request.missingClasses,
            libraryDigests: libraryDigests, digests: request.digests)
        : nil
    moduleIndexSeconds = Date().timeIntervalSince(moduleIndexStarted)
    if let moduleIndex { moduleIndexMetrics = moduleIndex.metrics }
    // Generate the modules in parallel, and look for their objects in the
    // cache. Only the LLVM IR of those that are not there goes to a file, so
    // the text is not retained for every class at once. Results are in module
    // order, so linking stays deterministic. Collects blockers across the
    // closure.
    struct GeneratedModule: Sendable {
        var className: String
        var methodCount: Int
        var digest = ""
        var cached = false
        var irBytes = 0
        var reflectionMetadataBytes = 0
        var skippedIR = false
        var diagnostics: [UnsupportedDiagnostic] = []
        var viaJavaIR = 0
        var javaIRFallbacks = 0
        var facts: Set<Fact>?
        var inlines = 0
        var oURL: URL
    }
    let moduleMethods = byClass
    let earlierObjects = moduleIndex?.objects ?? [:]
    let verifyModuleIndex = request.verifyModuleIndex
        || ProcessInfo.processInfo.environment["SPACEBOUND_VERIFY_MODULE_INDEX"] != nil
    let throwingMethods = unsupportedMethods
    // Persistent workers receive IR modules as they are generated rather
    // than waiting for every module to finish first. On short builds the
    // module-generation stage is too small to amortize sharing the CPU with
    // Clang, so the pipeline is enabled only above a module-count threshold.
    // The environment override is useful for benchmarking either mode.
    let pipelineOverride = ProcessInfo.processInfo.environment["SPACEBOUND_BACKEND_PIPELINE"]
    let useBackendPipeline = pipelineOverride.map { $0 != "0" && $0.lowercased() != "false" }
        ?? (moduleNames.count >= 1024)
    backendPipelineEnabled = useBackendPipeline
    // While Swift module generation and Clang compile overlap, divide the
    // process budget between them instead of running both at full width.
    let pipelineCodegenJobs = useBackendPipeline && jobs > 1 ? max(1, jobs / 3) : jobs
    let pipelineBackendJobs = useBackendPipeline && jobs > 1 ? max(1, jobs - pipelineCodegenJobs) : jobs
    let backend = BackendExecutor(
        compiler: compiler, width: pipelineBackendJobs, pipeline: useBackendPipeline)
    backend.start()
    // Whatever ends the build early; nothing is left after a wait.
    defer { backend.abort() }
    // The runtime depends on no module, and its largest unit takes longer than
    // anything after the last module, so its units compile from the start.
    let runtimeURL = URL(fileURLWithPath: request.runtimeDir)
    let runtime = try RuntimeSources.load(directory: runtimeURL, targetTriple: report.targetTriple)
    var runtimeObjects = runtime.units.map { tempDir.appendingPathComponent($0.objectName) }
    let targetFlags = ["--target=\(report.targetTriple)"] + targetSDKFlags(report.targetTriple)
    // A library keeps the names of its runtime to itself, so its objects
    // are not those of a program.
    let visibility = request.swiftLibrary != nil ? ["-fvisibility=hidden"] : []
    for (index, unit) in runtime.units.enumerated() {
        let digest = compiler.digest(language: .runtime, key: ["unit", unit.source, unit.digest] + visibility)
        if let cachedURL = compiler.cachedObjectURL(digest: digest) {
            runtimeObjects[index] = cachedURL
            continue
        }
        runtimeMisses += 1
        backend.submitSingle(
            language: .runtime, digest: digest,
            args: [
                "-c", runtimeURL.appendingPathComponent(unit.source).path,
                "-o", runtimeObjects[index].path, "-I", runtimeURL.path,
            ] + targetFlags + visibility,
            output: runtimeObjects[index])
    }
    if let directory = request.emitIR {
        do {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        } catch {
            throw BuildError.io("cannot create \(directory): \(error)")
        }
    }
    let generate = { @Sendable (className: String) throws -> GeneratedModule in
        try BuildCancellation.shared.check()
        let methods = moduleMethods[className] ?? []
        let unsupported = throwingMethods[className] ?? []
        var result = GeneratedModule(
            className: className, methodCount: methods.count,
            oURL: tempDir.appendingPathComponent("unused.o"))
        if className.utf8.count > longestClassName {
            result.diagnostics = [
                UnsupportedDiagnostic(
                    context: MethodContext(className: className, methodName: "", descriptor: ""), offset: nil,
                    message: "the name of this class is longer than \(longestClassName) bytes (the JVM limit)")
            ]
            return result
        }
        if !verifyModuleIndex, request.emitIR == nil, let digest = earlierObjects[className],
            let cachedURL = compiler.cachedObjectURL(digest: digest)
        {
            result.digest = digest
            result.cached = true
            result.skippedIR = true
            result.oURL = cachedURL
            return result
        }
        let base = temporaryName(for: className)
        result.oURL = tempDir.appendingPathComponent("\(base).o")
        let text: [UInt8]
        var consulted: Set<String> = []
        var layouts: Set<String> = []
        // What the module reads of the rest of the program.
        let reads = FactRecorder()
        let moduleContext = inliningContext.recording(reads)
        if methods.isEmpty, unsupported.isEmpty {
            do {
                (text, layouts, result.reflectionMetadataBytes) = try generateMetadataModule(
                    allClasses[className]!, context: moduleContext)
            } catch let error as UnsupportedDiagnostic {
                result.diagnostics = [error]
                return result
            }
        } else {
            let generated = generateModuleLenient(
                allClasses[className]!, methods: methods, unsupported: unsupported, context: moduleContext)
            (text, result.diagnostics, result.viaJavaIR) = (generated.module, generated.diagnostics, generated.viaJavaIR)
            result.javaIRFallbacks = generated.javaIRFallbacks
            consulted = generated.consultedInlines
            layouts = generated.consultedLayouts
            result.reflectionMetadataBytes = generated.reflectionMetadataBytes
            if !result.diagnostics.isEmpty { return result }
        }
        result.irBytes = text.count
        if let directory = request.emitIR {
            let file = URL(fileURLWithPath: directory, isDirectory: true).appendingPathComponent("\(base).ll")
            do {
                try Data(text).write(to: file)
            } catch {
                throw BuildError.io("cannot write \(file.path): \(error)")
            }
        }
        result.digest = compiler.moduleDigest(text)
        if verifyModuleIndex, let expected = earlierObjects[className], expected != result.digest {
            throw BuildError.io(
                "module-index check failed for \(dotted(className)): reused object would differ")
        }
        if moduleIndex != nil {
            result.facts = reads.facts.union(consulted.map(Fact.inline)).union(layouts.map(Fact.type))
        }
        result.inlines = consulted.count { inliningContext.inlineBodies[$0]?.isEmpty == false }
        if let cachedURL = compiler.cachedObjectURL(digest: result.digest) {
            result.cached = true
            result.oURL = cachedURL
        } else {
            backend.submitIR(
                ObjectCompiler.IRJob(
                    digest: result.digest, name: dotted(className), ir: text, output: result.oURL))
        }
        return result
    }
    var modules: [GeneratedModule] = []
    BuildTrace.shared?.phase("module-generation")
    let moduleGenerationStarted = Date()
    do {
        if request.inventory == .failFast {
            for className in moduleNames {
                modules.append(try generate(className))
                if !modules.last!.diagnostics.isEmpty {
                    codegenStoppedEarly = true
                    break
                }
            }
        } else {
            modules = try parallelMap(items: moduleNames, width: pipelineCodegenJobs, work: generate)
        }
    } catch {
        backend.abort()
        try failKeepingTemp(error)
    }
    let moduleGenerationEnded = Date()
    BuildTrace.shared?.phase("after-generation")
    moduleGenerationSeconds = moduleGenerationEnded.timeIntervalSince(moduleGenerationStarted)
    codegenModulesAttempted = modules.count
    metadataModules = modules.filter { $0.methodCount == 0 }.count
    irBytesGenerated = modules.reduce(0) { $0 + $1.irBytes }
    reflectionMetadataBytes = modules.reduce(0) { $0 + $1.reflectionMetadataBytes }
    methodsEmitted = modules.reduce(0) { $0 + $1.methodCount }
    // A module whose object was reused is not generated, and counts as none.
    methodsViaJavaIR = modules.reduce(0) { $0 + $1.viaJavaIR }
    javaIRFallbacks = modules.reduce(0) { $0 + $1.javaIRFallbacks }
    crossClassInlines = modules.reduce(0) { $0 + $1.inlines }
    irCacheHits = modules.filter(\.skippedIR).count
    modulesReused = irCacheHits
    modulesRegenerated = modules.count - modulesReused
    changedModules = modules.filter { !$0.skippedIR }.map(\.className)
    let codegenDiagnostics = modules.flatMap(\.diagnostics)
    analyses.removeAll(keepingCapacity: false)
    let codegenSeconds = Date().timeIntervalSince(codegenStarted)
    if !codegenDiagnostics.isEmpty {
        backend.abort()
        if let path = request.statsJson {
            try? writeStatsFile(
                statsData(makeStats(
                    linked: false, diagnosticCount: codegenDiagnostics.count, classCount: byClass.count,
                    clangInvocations: 0, codegenSeconds: codegenSeconds, clangSeconds: 0, linkSeconds: 0),
                    reachability: reachSnapshot),
                path: path)
        }
        if request.verbose { printPaths(to: codegenDiagnostics, foundIn: reachability.foundIn) }
        throw BuildError.diagnostics(
            codegenDiagnostics.sorted { $0.description < $1.description })
    }

    // Runtime + launcher go through the same cache.
    BuildTrace.shared?.phase("runtime-and-resources")
    let resourcesStarted = Date()
    let mainMangled = mangleMethod(className: mainBinaryName, name: "main", descriptor: "([Ljava/lang/String;)V")
    let launcherC = tempDir.appendingPathComponent("_launcher.c")
    var launcherO = tempDir.appendingPathComponent("_launcher.o")
    // Library/pack classes are part of the program even though this build
    // does not scan their bodies; class resources named from them must stay
    // available to ClassLoader.getResource.
    var resourceClasses = reachability.classes.union(applicationClasses).union(universe.libNames)
    let resourcePatterns = request.resourceMode == .compact
        ? hints.flatMap(\.resourcePatterns) : []
    if request.resourceMode == .compact {
        let allInputClasses = resourceCatalog?.indexedBinaryNames() ?? Array(workingClasses.keys)
        for name in allInputClasses where resourcePatterns.contains(where: {
            resourcePatternMatches($0, name + ".class")
        }) {
            resourceClasses.insert(name)
        }
    }
    let roots = inputRoots(request.inputs)
    var resourceApplicationRoots = Set(roots)
    for root in roots { resourceApplicationRoots.insert(root + "/BOOT-INF/classes") }
    var resourceInputs: [Resource] = reachability.findsResources
        ? try inputResources(request.inputs, classes: resourceClasses, catalog: resourceCatalog) : []
    if reachability.findsResources, let jdkCatalog {
        resourceInputs += try jdkCatalog.classResources(for: universe.all)
    }
    let selection = selectResources(
        resourceInputs, mode: request.resourceMode, patterns: resourcePatterns,
        applicationRoots: resourceApplicationRoots)
    let resources = ResourceImage(
        selection.resources, classes: resourceClasses, compress: request.resourceMode == .compact)
    var resourceStats = selection.report
    resourceStats.selectedEntries = resources.stats.selectedEntries
    resourceStats.payloadBytes = resources.stats.payloadBytes
    resourceStats.deduplicatedBytes = resources.stats.deduplicatedBytes
    resourceStats.compressedBytesSaved = resources.stats.compressedBytesSaved
    resourceStats.compressedEntries = resources.stats.compressedEntries
    resourceReport = resourceStats
    if request.resourceMode == .compact {
        let summary = [
            "spacebound: resource mode: compact",
            "\(resourceStats.selectedEntries) entries selected",
            "\(resourceStats.omittedEntries) omitted",
            "\(resourceStats.fullArchiveRoots) full archive roots",
            "\(resourceStats.virtualRoots) virtual roots",
            "payload \(resourceStats.payloadBytes) bytes",
            "\(resourceStats.compressedBytesSaved) saved by compression",
            "\(resourceStats.deduplicatedBytes) deduplicated",
        ].joined(separator: "; ")
        writeStandardError(summary + "\n")
    }
    let resourceFile = tempDir.appendingPathComponent("_resources.bin")
    let launcherSource = launcherSource(
        library: request.swiftLibrary, exports: exports,
        mainMangled: mainMangled,
        mainGuard: initGuardClass(for: mainBinaryName, context: codegenContext).map(mangleGuard),
        // The JDK's class descriptors have a cycle of initializers that only
        // this order gets through. On the JVM the first lambda that is linked
        // initializes this class early, which here happens at build time.
        descriptorGuard: initGuardClass(for: "java/lang/constant/ConstantDescs", context: codegenContext)
            .map(mangleGuard),
        context: codegenContext, generics: reachability.readsGenerics,
        charsets: reachability.convertsCharsets, otherCharsets: reachability.findsOtherCharsets, resources: resources,
        release: jdkRelease,
        messages: try jdkMessages(javaHome: jdkRelease?.javaHome, catalog: jdkCatalog),
        outlines: try codegenContext.hasMemberClasses
            ? jdkCatalog.map { try outlines(of: reachability.classes, classes: reachability.classes.compactMap { workingClasses[$0] }, catalog: $0) } ?? []
            : [],
        sharedPackages: SharedPackage.all(of: request),
        registrationSymbols: Array(Set(
            moduleNames.map { "sb_registration_\(mangleComponent($0))" }
            + universe.libNames.map { "sb_registration_\(mangleComponent($0))" }
        )).sorted(), springAot: request.springAotApplication != nil)
    BuildTrace.shared?.phase("resource-hash-and-support-digests")
    var resourceHash = SHA256.Digest()
    resources.data.withUnsafeBytes { resourceHash.update($0) }
    let resourceDigest = resourceHash.finalize()

    // Runtime and launcher support objects share the persistent backend pool
    // with the IR modules that began compiling during module generation.
    struct ClangJob: Sendable {
        var language: ObjectCompiler.Language
        var digest: String
        var args: [String]
        var output: URL
    }
    var clangJobs: [ClangJob] = []
    var backendStats = BackendStats()
    do {
        try launcherSource.write(to: launcherC, atomically: true, encoding: .utf8)
        try resources.data.write(to: resourceFile)
        resourceSeconds = Date().timeIntervalSince(resourcesStarted)
        resourcesBytes = resources.data.count
        let launcherDigest = compiler.digest(
            language: .c,
            key: [
                "source", launcherSource, runtime.headerDigest, resourceDigest,
                request.resourceMode.rawValue,
            ] + visibility)
        if let cachedURL = compiler.cachedObjectURL(digest: launcherDigest) {
            launcherO = cachedURL
        } else {
            clangJobs.append(ClangJob(
                language: .c, digest: launcherDigest,
                args: [
                    "-c", launcherC.path, "-o", launcherO.path, "-I", runtimeURL.path,
                    "-DSPACEBOUND_RESOURCES=\"\(resourceFile.path)\"",
                ] + targetFlags + visibility,
                output: launcherO))
        }
        for job in clangJobs {
            backend.submitSingle(
                language: job.language, digest: job.digest, args: job.args, output: job.output)
        }
        supportObjectMisses = runtimeMisses + clangJobs.count
        objectsCompiled = modules.filter { !$0.cached }.count + supportObjectMisses
        BuildTrace.shared?.phase("backend-wait")
        backend.finishProducing()
        backendStats = try backend.wait()
        for (index, unit) in runtime.units.enumerated() {
            // What came from the cache took no time.
            if let seconds = backendStats.singleSeconds[runtimeObjects[index].path] {
                runtimeUnitSeconds[unit.source] = seconds
            }
        }
        clangSupportSeconds = backendStats.supportTaskSeconds
        backendModulesSumSeconds = backendStats.moduleTaskSeconds
        backendIRModules = backendStats.irModules
        backendCompileSeconds = backendStats.moduleCompileSeconds
        llvmParseSeconds = backendStats.parseSeconds
        llvmOptimizeSeconds = backendStats.optimizeSeconds
        llvmEmitSeconds = backendStats.emitSeconds
        lineTableSeconds = backendStats.moduleLineTableSeconds
        cacheStoreSeconds = backendStats.moduleStoreSeconds
        backendClangProcesses = backendStats.clangProcesses
        if let first = backendStats.firstWorkStarted, let last = backendStats.lastWorkEnded {
            backendSpanSeconds = last.timeIntervalSince(first)
        }
        if let irStart = backendStats.firstIRStarted, let irEnd = backendStats.lastIREnded {
            let overlapStart = max(irStart, moduleGenerationStarted)
            let overlapEnd = min(irEnd, moduleGenerationEnded)
            pipelineOverlapSeconds = max(0, overlapEnd.timeIntervalSince(overlapStart))
        }
        BuildTrace.shared?.phase("module-index-store")
        if irCacheHits < modules.count {
            var updates: [String: (digest: String, facts: Set<Fact>)] = [:]
            for module in modules where !module.skippedIR {
                updates[module.className] = (module.digest, module.facts ?? [])
            }
            if let stored = moduleIndex?.store(updates: updates) {
                moduleIndexStore = stored
            }
        }
    } catch {
        backend.abort()
        try failKeepingTemp(error)
    }
    if request.verbose {
        for module in modules {
            if module.methodCount == 0 {
                print("spacebound: metadata \(dotted(module.className))")
            } else {
                print("spacebound: compile \(dotted(module.className)) (\(module.methodCount) methods)")
            }
        }
    }
    BuildTrace.shared?.phase("cache-accounting-and-prune")
    let objectFiles = modules.map(\.oURL.path)
    let cacheMisses = supportObjectMisses + modules.filter { !$0.cached }.count
    let supportJobs = runtime.units.count + 1
    let cacheHits = modules.count + supportJobs - cacheMisses
    let clangInvocations = cacheMisses
    // Per-layer cache accounting. A module whose object was found by the
    // module index counts as a module-index hit; one whose IR was regenerated
    // but whose identical object was already in the object store is an object hit.
    runtimeUnits = runtime.units.count
    objectHits = modules.filter { $0.cached && !$0.skippedIR }.count + (supportJobs - supportObjectMisses)
    objectMisses = modules.filter { !$0.cached }.count + supportObjectMisses
    moduleIndexHits = irCacheHits
    moduleIndexMisses = modules.count - moduleIndexHits
    // Whose code the cache gave, and whose it did not have.
    let locations = universe.lazyCatalog?.indexedLocations() ?? [:]
    func archive(_ name: String) -> Substring? {
        locations[name].map { location in
            location.displayName.prefix(upTo: location.displayName.lastIndex(of: "!")
                ?? location.displayName.startIndex)
        }
    }
    let mainArchive = archive(mainBinaryName)
    for module in modules {
        let name = module.className
        let layer = isPlatformClassName(name) || name.hasPrefix("spacebound/")
            ? "jdk" : archive(name).map { $0 == mainArchive } ?? true ? "application" : "library"
        let outcome = module.skippedIR ? "reused" : module.cached ? "same_object" : "compiled"
        moduleLayers[layer, default: ["reused": 0, "same_object": 0, "compiled": 0]][outcome, default: 0] += 1
    }
    cacheContextChanges = moduleIndex?.contextChanges ?? []
    if request.verbose, moduleIndex != nil {
        for (layer, counts) in moduleLayers.sorted(by: { $0.key < $1.key }) {
            print("spacebound: cache \(layer): \(counts["reused"]!) reused, "
                + "\(counts["same_object"]!) of the same object, \(counts["compiled"]!) compiled")
        }
        if !cacheContextChanges.isEmpty {
            print("spacebound: cache holds no modules for this build; the nearest differ in "
                + cacheContextChanges.joined(separator: ", "))
        }
    }
    if let moduleIndex {
        for module in modules where !module.skippedIR {
            let reason: String
            if verifyModuleIndex, moduleIndex.objects[module.className] != nil {
                reason = "forced regeneration (--verify-module-index)"
            } else if let miss = moduleIndex.missReasons[module.className] {
                reason = miss.rawValue
                if let fact = moduleIndex.missFacts[module.className] { missFacts[module.className] = fact }
            } else if moduleIndex.objects[module.className] != nil {
                reason = "cached object missing, unreadable or damaged"
            } else {
                reason = "not in module index"
            }
            missReasonCounts[reason, default: 0] += 1
        }
    }
    // A few large builds a day would fill a disk in the end.
    let summaryBytes = reachCache?.store?.fullBytesWritten ?? 0
    if summaryBytes > 0 { objectCache?.adjustUsage(by: Int64(summaryBytes)) }
    // Also after an edit, which grows the cache a little each time. Under the
    // limit, this reads one number.
    if cacheMisses > 0 || summaryBytes > 0 { objectCache?.prune() }
    let clangSeconds = backendSpanSeconds

    let jdkClasses = modules.map(\.className).filter { name in
        allClasses[name] != nil && (name.hasPrefix("java/") || name.hasPrefix("jdk/"))
    }.sorted()
    return LinkStage(PendingLink(
        request: request, report: report, scratch: scratch, archives: universe.archives, exports: exports,
        modules: modules.map(\.digest), objects: objectFiles + runtimeObjects.map(\.path) + [launcherO.path],
        runtime: runtime.units.map { "\($0.source) \($0.digest)" }.joined(separator: "\n"),
        launcher: launcherSource + runtime.headerDigest + resourceDigest + request.resourceMode.rawValue,
        methodCount: reachability.methods.count, classCount: byClass.count,
        clangInvocations: clangInvocations, codegenSeconds: codegenSeconds, warnings: warnings,
        reachSnapshot: reachSnapshot, started: started,
        stats: makeStats(
            linked: true, diagnosticCount: 0, classCount: byClass.count, clangInvocations: clangInvocations,
            cacheHits: cacheHits, cacheMisses: cacheMisses,
            codegenSeconds: codegenSeconds, clangSeconds: clangSeconds, linkSeconds: 0, jdkClasses: jdkClasses),
        unlinkedStats: makeStats(
            linked: false, diagnosticCount: 0, classCount: byClass.count, clangInvocations: clangInvocations,
            codegenSeconds: codegenSeconds, clangSeconds: 0, linkSeconds: 0)))
}

/// The statistics as a file has them, with those of the reachability snapshot,
/// once it is written.
private func statsData(_ stats: [String: Any], reachability: ReachabilitySnapshot?) throws -> Data {
    let reachabilityDelta = reachability?.finishedMetrics() ?? ReachabilityDeltaMetrics()
    let delta: [String: Any] = [
        "reachability_delta_calls_reused": reachabilityDelta.callsReused,
        "reachability_delta_methods_reused": reachabilityDelta.methodsReused,
        "reachability_delta_methods_reanalyzed": reachabilityDelta.methodsReanalyzed,
        "reachability_delta_edges_compared": reachabilityDelta.edgesCompared,
        "reachability_delta_changed_classes": reachabilityDelta.changedClasses,
        "reachability_delta_effects_changed": reachabilityDelta.effectsChanged,
        "reachability_delta_added_actions": reachabilityDelta.addedActions,
        "reachability_delta_summaries_decoded": reachabilityDelta.summariesDecoded,
        "reachability_delta_newly_reachable_classes": reachabilityDelta.newlyReachableClasses,
        "reachability_delta_newly_reachable": reachabilityDelta.newlyReachable,
        "reachability_delta_newly_unreachable": reachabilityDelta.newlyUnreachable,
        "reachability_delta_seconds": reachabilityDelta.seconds,
        "reachability_delta_save_seconds": reachabilityDelta.saveSeconds,
        "reachability_delta_bytes_read": reachabilityDelta.bytesRead,
        "reachability_delta_bytes_written": reachabilityDelta.bytesWritten,
        "reachability_delta_fallbacks": reachabilityDelta.fallbacks.values.reduce(0, +),
        "reachability_delta_fallback_reasons": Dictionary(
            uniqueKeysWithValues: reachabilityDelta.fallbacks.map { ($0.key.rawValue, $0.value) }),
        "reachability_delta_fallback_detail": reachabilityDelta.detail,
    ]
    do {
        return try JSONSerialization.data(
            withJSONObject: stats.merging(delta) { _, new in new }, options: [.prettyPrinted, .sortedKeys])
    } catch {
        throw BuildError.io("cannot write stats JSON: \(error)")
    }
}

/// A directory of objects, removed with its last owner.
private final class ScratchDirectory {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("spacebound-build-\(UUID().uuidString)")

    init() throws {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            throw BuildError.io("cannot create temp dir: \(error)")
        }
    }

    deinit {
        if BuildTrace.keepsTemporaries {
            writeStandardError("spacebound: trace kept \(url.path)\n")
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

/// What a build still has to do once its objects are made.
private struct LinkStage {
    let run: () throws -> BuildOutcome

    init(outcome: BuildOutcome) { run = { outcome } }
    init(_ link: PendingLink) { run = link.run }
}

/// Everything the link needs, and nothing of the program's classes.
private struct PendingLink {
    let request: BuildRequest
    let report: ToolchainReport
    let scratch: ScratchDirectory
    let archives: [String]
    let exports: ExportedAPI
    /// The digest of each module, then the objects to link.
    let modules: [String]
    let objects: [String]
    let runtime: String
    let launcher: String
    let methodCount: Int
    let classCount: Int
    let clangInvocations: Int
    let codegenSeconds: Double
    let warnings: [String]
    let reachSnapshot: ReachabilitySnapshot?
    let started: Date
    /// Of a build that links, and of one whose link fails.
    let stats: [String: Any]
    let unlinkedStats: [String: Any]

    func run() throws -> BuildOutcome {
        let clang = report.clang
        var clangInvocations = clangInvocations
        // Link to a temp path, then rename over the output. Library archives
        // link whole: static archives only pull referenced members, which would
        // leave class registrations (module constructors) behind.
        // A repeated build to the same `-o` with an unchanged stamp skips the
        // link (Apple ld stamps LC_UUID, so the binary itself is not comparable).
        // A different `-o` is a different stamp and still links.
        BuildTrace.shared?.phase("link-stamp")
        let linkStarted = Date()
        if let library = request.swiftLibrary {
            try SwiftPackageLayout(library, target: report.targetTriple).write(exports)
        }
        let outputPath = canonicalOutputPath(request.output)
        let archiveDigests: [(String, String)] = archives.map { path in
            let bytes = (try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)) ?? Data()
            return (path, bytes.withUnsafeBytes { SHA256.hex($0) })
        }
        // Apple's linker stamps the oldest macOS of the machine on a program that
        // names no target.
        let linkFlags = request.swiftLibrary != nil ? ["library"] : unusedCodeFlags(targetTriple: report.targetTriple)
            + (report.targetTriple.contains("apple") ? ["-lcompression", "--target=\(report.targetTriple)"] : [])
        let stamp = renderLinkStamp(
            target: report.targetTriple, abi: Toolchain.runtimeABIVersion,
            version: Toolchain.version, clang: clang.path, optimization: request.optimization,
            output: outputPath, linkerFlags: linkFlags,
            modules: modules,
            runtime: runtime,
            launcher: launcher,
            archives: archiveDigests, profile: request.profile)
        let stampURL = request.cacheDir.map { dir in
            URL(fileURLWithPath: dir, isDirectory: true)
                .appendingPathComponent("links", isDirectory: true)
                .appendingPathComponent(SHA256.hex(outputPath) + ".stamp")
        }
        var linkSkipped = false
        if let stampURL,
            let identity = fileIdentity(outputPath),
            let existing = try? String(contentsOf: stampURL, encoding: .utf8),
            existing == stamp + "file \(identity)\n"
        {
            linkSkipped = true
            if request.verbose {
                print("spacebound: link up to date, skipped")
            }
        } else {
            BuildTrace.shared?.phase("link")
            let outputURL = URL(fileURLWithPath: outputPath)
            let outputParent = outputURL.deletingLastPathComponent()
            let linkTempDir = outputParent.appendingPathComponent(
                ".spacebound-link-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)")
            do {
                try FileManager.default.createDirectory(at: linkTempDir, withIntermediateDirectories: true)
            } catch {
                throw BuildError.io("cannot create link temp directory: \(error)")
            }
            defer { try? FileManager.default.removeItem(at: linkTempDir) }
            // Keep the final basename so ld's LC_UUID/code-signature inputs do not
            // depend on the temporary path.
            let tmpOut = linkTempDir.appendingPathComponent(outputURL.lastPathComponent).path
            let archiveArgs: [String]
            if archives.isEmpty {
                archiveArgs = []
            } else if report.targetTriple.contains("apple") {
                archiveArgs = ["-Wl,-all_load"] + archives
            } else {
                archiveArgs = ["-Wl,--whole-archive"] + archives + ["-Wl,--no-whole-archive"]
            }
            do {
                if let library = request.swiftLibrary {
                    try linkLibrary(
                        objects, archives: archives,
                        exports: cFunctionNames(exports, module: "C" + library.name), clang: clang.path,
                        target: report.targetTriple, directory: scratch.url, output: tmpOut)
                } else {
                    try runClang(
                        clang.path, args: objects + archiveArgs + linkFlags + ["-o", tmpOut],
                        commandSummary: "clang \(objects.count) objects ... -o \(request.output)")
                }
                clangInvocations += 1
            } catch {
                if let path = request.statsJson {
                    var failed = unlinkedStats
                    var times = failed["seconds"] as? [String: Any] ?? [:]
                    times["link"] = Date().timeIntervalSince(linkStarted)
                    times["total"] = Date().timeIntervalSince(started)
                    failed["seconds"] = times
                    try? writeStatsFile(statsData(failed, reachability: reachSnapshot), path: path)
                }
                throw error
            }
            // Publish atomically: rename replaces any previous executable only
            // once the new link is complete. A failed build never truncates or
            // removes the last successful output.
            if rename(tmpOut, request.output) != 0 {
                let reason = String(cString: strerror(errno))
                try? FileManager.default.removeItem(atPath: tmpOut)
                throw BuildError.io("cannot publish \(request.output): \(reason)")
            }
            if let stampURL {
                do {
                    try FileManager.default.createDirectory(
                        at: stampURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    // With the identity of the file, because something else may
                    // write to the same path before the next build.
                    try (stamp + "file \(fileIdentity(outputPath) ?? "")\n").write(to: stampURL, atomically: true, encoding: .utf8)
                } catch {
                    writeStandardError("spacebound: could not record link stamp: \(error)\n")
                }
            }
        }
        BuildTrace.shared?.phase("stats")
        let linkSeconds = Date().timeIntervalSince(linkStarted)
        if request.verbose {
            print("spacebound: linked \(request.output) (\(methodCount) methods, \(classCount) classes)")
        }

        var linked = stats
        linked["clang_invocations"] = clangInvocations
        linked["link_skipped"] = linkSkipped
        if request.swiftLibrary == nil,
            let attributes = try? FileManager.default.attributesOfItem(atPath: request.output),
            let size = attributes[.size] as? NSNumber
        {
            linked["output_bytes"] = size.intValue
        }
        var layers = linked["cache_layers"] as? [String: Any] ?? [:]
        layers["link"] = ["skipped": linkSkipped]
        linked["cache_layers"] = layers
        linked["peak_rss_bytes"] = peakResidentSetBytes()
        var times = linked["seconds"] as? [String: Any] ?? [:]
        times["link"] = linkSeconds
        times["total"] = Date().timeIntervalSince(started)
        linked["seconds"] = times
        let data = try statsData(linked, reachability: reachSnapshot)
        if let path = request.statsJson { try writeStatsFile(data, path: path) }
        return BuildOutcome(stats: data, warnings: warnings)
    }
}

/// What every object of a build depends on.
func objectKeyPrefix(_ toolchain: ToolchainReport) -> [String] {
    [
        Toolchain.version, String(Toolchain.runtimeABIVersion),
        toolchain.clang.path, toolchain.clangVersion, toolchain.targetTriple,
    ] + clangEnvironment
}

/// Total size in bytes of files under the given inputs (JARs and class
/// directories), for build statistics.
func totalInputBytes(_ paths: [String]) -> Int {
    var total = 0
    for path in paths {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { continue }
        if !isDirectory.boolValue {
            let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber
            total += size?.intValue ?? 0
            continue
        }
        guard let enumerator = FileManager.default.enumerator(atPath: path) else { continue }
        for case let name as String in enumerator {
            let file = path + "/" + name
            var subdirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: file, isDirectory: &subdirectory), !subdirectory.boolValue
            else { continue }
            let size = (try? FileManager.default.attributesOfItem(atPath: file))?[.size] as? NSNumber
            total += size?.intValue ?? 0
        }
    }
    return total
}

/// Peak resident set size of this process. Darwin reports bytes; Linux
/// reports kilobytes, which are normalized here.
func peakResidentSetBytes() -> Int {
    var usage = rusage()
    #if canImport(Darwin)
    guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
    return Int(usage.ru_maxrss)
    #else
    // Glibc imports RUSAGE_SELF as an enum, but getrusage takes an integer.
    guard getrusage(__rusage_who_t(RUSAGE_SELF.rawValue), &usage) == 0 else { return 0 }
    return Int(usage.ru_maxrss) * 1024
    #endif
}

/// Equality record for skipping a relink. Modules are given by the digest of
/// their object, and the runtime is hashed; archive paths are paired with the SHA-256 of the `.a` bytes
/// (`ar` timestamps mean the archive is not compared as text). The module
/// digests come from IR rather than objects, so the level and profile need
/// their own lines.
func renderLinkStamp(
    target: String, abi: Int, version: String, clang: String,
    optimization: OptimizationLevel, output: String, linkerFlags: [String] = [],
    modules: [String], runtime: String, launcher: String, archives: [(String, String)],
    profile: CompilationProfile = .standard
) -> String {
    var lines = [
        "target \(target)",
        "abi \(abi)",
        "version \(version)",
        "clang \(clang)",
        "profile \(profile.rawValue)",
        "opt \(optimization.rawValue)",
        "link \(linkerFlags.joined(separator: " "))",
        "output \(output)",
        "runtime \(SHA256.hex(runtime))",
        "launcher \(SHA256.hex(launcher))",
    ]
    for (index, module) in modules.enumerated() {
        lines.append("module \(index) \(module)")
    }
    for (path, digest) in archives {
        lines.append("archive \(path) \(digest)")
    }
    return lines.joined(separator: "\n") + "\n"
}

/// `standardizedFileURL` drops a `/private` prefix only once the file
/// exists, which would give a fresh output a different stamp than its
/// rebuild; the parent directory exists either way, so resolve that. The
/// directories of a Swift package may not, so then resolve their parent.
func canonicalOutputPath(_ output: String) -> String {
    let url = URL(fileURLWithPath: output).standardizedFileURL
    let parent = url.deletingLastPathComponent().path
    guard let resolved = realpath(parent, nil) else {
        return parent == url.path || parent == "/"
            ? url.path : canonicalOutputPath(parent) + "/" + url.lastPathComponent
    }
    defer { free(resolved) }
    return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
        .appendingPathComponent(url.lastPathComponent).path
}

extension MethodRef {
    /// Among `GenericReflection.methods`.
    fileprivate var takesTwoReferences: Bool {
        descriptor.prefix { $0 != ")" }.filter { $0 == ";" }.count == 2
    }
}

/// The files of the inputs, each below the name of its input.
/// Services whose provider cannot run in a native image. Hibernate's ByteBuddy
/// provider defines proxy classes at runtime; without its registration,
/// Hibernate uses its no-proxy BytecodeProvider.
private let suppressedServiceResources: Set<String> = [
    "META-INF/services/org.hibernate.bytecode.spi.BytecodeProvider"
]

private func inputRoots(_ inputs: [String]) -> [String] {
    var roots = Set<String>()
    return inputs.enumerated().map { index, path in
        let name = URL(fileURLWithPath: path).standardizedFileURL.lastPathComponent
        let root = roots.contains(name) ? "\(index)/\(name)" : name
        roots.insert(root)
        return root
    }
}

private func inputResources(
    _ inputs: [String], classes: Set<String>, catalog: LazyClassCatalog?
) throws -> [Resource] {
    let roots = inputRoots(inputs)
    return try inputs.enumerated().flatMap { index, path in
        let root = roots[index]
        let resources: [Resource]
        if let catalog {
            resources = try catalog.resources(path: path, root: root, includeClassBytes: classes)
        } else {
            resources = try ClassSource.resources(path: path, root: root, includeClassBytes: classes)
        }
        return resources.filter { !suppressedServiceResources.contains($0.name) }
    }
}

/// The classes that files of the inputs name for each service, as `ServiceLoader`
/// reads them.
func inputServiceProviders(_ inputs: [String], catalog: LazyClassCatalog?) -> [String: [String]] {
    let directory = "META-INF/services/"
    var result: [String: [String]] = [:]
    for input in inputs {
        // Their classes were read before, so the files can be too.
        let resources = try? (catalog?.resources(path: input, root: "", directory: directory)
            ?? ClassSource.resources(path: input, root: "", directory: directory))
        for resource in resources ?? [] where !suppressedServiceResources.contains(resource.name) {
            guard let data = resource.data else { continue }
            let service = resource.name.dropFirst(directory.count).replacingOccurrences(of: ".", with: "/")
            let names = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map {
                $0.prefix { $0 != "#" }.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ".", with: "/")
            }
            result[service, default: []] += names.filter { !$0.isEmpty }
        }
    }
    return result
}

/// The files of the inputs, for a program that looks for them.
struct ResourceImage {
    struct Entry {
        let root: String
        let name: String
        let offset: Int
        /// -1 for a directory, and -2 for the file of a class that is not
        /// part of the program.
        let size: Int
        let compressedSize: Int
    }

    /// Deduplication key that hashes only the length and edge bytes; equality
    /// still compares the full Data, so collisions cost a memcmp but large
    /// nested archives do not hash megabytes on every lookup.
    private struct DataKey: Hashable {
        let data: Data
        let digest: Int

        init(_ data: Data) {
            self.data = data
            var hasher = Hasher()
            data.withUnsafeBytes { raw in
                hasher.combine(raw.count)
                let edge = min(64, raw.count)
                var index = 0
                while index < edge {
                    hasher.combine(raw[index])
                    index += 1
                }
                index = max(edge, raw.count - 64)
                while index < raw.count {
                    hasher.combine(raw[index])
                    index += 1
                }
            }
            digest = hasher.finalize()
        }

        static func == (a: DataKey, b: DataKey) -> Bool { a.data == b.data }
        func hash(into hasher: inout Hasher) { hasher.combine(digest) }
    }

    struct Stats: Sendable {
        var selectedEntries = 0
        var payloadBytes = 0
        var deduplicatedBytes = 0
        var compressedBytesSaved = 0
        var compressedEntries = 0
    }

    private(set) var entries: [Entry] = []
    private(set) var data = Data()
    private(set) var stats = Stats()

    init(_ resources: [Resource], classes: Set<String>, compress: Bool = false) {
        var seen = Set<String>()
        var locations = [DataKey: ResourceLocation]()
        var members = [String: ResourceLocation]()
        for resource in resources where seen.insert("\(resource.root)/\(resource.name)").inserted {
            let isLeftOut = resource.name.hasSuffix(".class") && !classes.contains(String(resource.name.dropLast(6)))
            let size = isLeftOut ? -2 : resource.data?.count ?? -1
            let path = "\(resource.root)/\(resource.name)"
            var location = ResourceLocation(offset: data.count)
            if size > 0, let bytes = resource.data {
                let key = DataKey(bytes)
                let isArchive = resource.isArchive || path.hasSuffix(".jar") || path.hasSuffix(".zip")
                if let existing = locations[key] {
                    location = existing
                    stats.deduplicatedBytes += bytes.count
                } else if let member = members[path], member.matches(bytes, in: data) {
                    location = member
                    stats.deduplicatedBytes += bytes.count
                } else if compress, !isArchive, bytes.count >= 256,
                    let compressed = rawDeflate(bytes), compressed.count < bytes.count
                {
                    location = ResourceLocation(offset: data.count, compressedSize: compressed.count)
                    data.append(compressed)
                    stats.compressedEntries += 1
                    stats.compressedBytesSaved += bytes.count - compressed.count
                } else {
                    data.append(bytes)
                }
                locations[key] = location
                if location.compressedSize == 0 && isArchive {
                    indexArchive(bytes, root: path, base: location.offset, members: &members)
                }
            }
            entries.append(Entry(root: resource.root, name: resource.name, offset: location.offset,
                                 size: size, compressedSize: location.compressedSize))
        }
        stats.selectedEntries = entries.count
        stats.payloadBytes = data.count
    }
}

private func launcherSource(
    library: SwiftLibrary?, exports: ExportedAPI,
    mainMangled: String, mainGuard: String?, descriptorGuard: String?, context: CodegenContext, generics: Bool, charsets: Bool, otherCharsets: Bool,
    resources: ResourceImage, release: JDKRelease?, messages: JDKMessages, outlines: [ClassOutline], sharedPackages: [SharedPackage],
    registrationSymbols: [String] = [], springAot: Bool = false
) -> String {
    func slot(_ name: String, _ descriptor: String) -> Int {
        vtableIndex(of: name, descriptor: descriptor, in: context) ?? -1
    }
    var lines = [
        "#include \"spacebound_runtime.h\"",
        "extern void \(mainMangled)(void *);",
    ]
    if !registrationSymbols.isEmpty {
        lines += registrationSymbols.map { "extern char \($0)[];" }
        lines.append("static const void *const sb_keep_registrations[] = {"
            + registrationSymbols.map { " (const void *)\($0)" }.joined(separator: ",") + " };")
    }
    if let mainGuard {
        lines.append("extern void \(mainGuard)(void);")
    }
    if let descriptorGuard, descriptorGuard != mainGuard {
        lines.append("extern void \(descriptorGuard)(void);")
    }
    if generics {
        let names = GenericReflection.methods.map {
            mangleMethod(className: $0.className, name: $0.name, descriptor: $0.descriptor)
        }
        // With the prototypes that `spacebound_generics_t` names.
        lines += zip(GenericReflection.methods, names).map { method, name in
            "extern void *\(name)(void *\(method.takesTwoReferences ? ", void *" : ""));"
        }
        lines.append("static const spacebound_generics_t generics = {\(names.joined(separator: ", "))};")
    }
    let converters = StringCharsets.methods.map {
        mangleMethod(className: $0.className, name: $0.name, descriptor: $0.descriptor)
    }
    let finder = mangleMethod(
        className: StringCharsets.finder.className, name: StringCharsets.finder.name,
        descriptor: StringCharsets.finder.descriptor)
    if charsets {
        lines.append("extern void *\(converters[0])(void *, void *), *\(converters[1])(void *, int, int, void *);")
    }
    if otherCharsets { lines.append("extern void *\(finder)(void *);") }
    if !resources.entries.isEmpty {
        lines += [
            "#ifdef __APPLE__",
            "#define DATA_SECTION \".section __TEXT,__const\\n\"",
            "#define DATA_SYMBOL \"_spacebound_resource_data\"",
            "#else",
            "#define DATA_SECTION \".section .rodata\\n\"",
            "#define DATA_SYMBOL \"spacebound_resource_data\"",
            "#endif",
            "__asm__(DATA_SECTION \".globl \" DATA_SYMBOL \"\\n\" DATA_SYMBOL \":\\n\"",
            "        \".incbin \\\"\" SPACEBOUND_RESOURCES \"\\\"\\n.byte 0\\n.text\\n\");",
            "extern const unsigned char spacebound_resource_data[];",
            "static const spacebound_resource_t resources[] = {",
        ]
        lines += resources.entries.map {
            "    {\"\(cEscape($0.root))\", \"\(cEscape($0.name))\", \($0.offset), \($0.size), \($0.compressedSize)},"
        }
        lines.append("};")
    }
    if !outlines.isEmpty {
        lines.append("static const spacebound_outline_t outlines[] = {")
        lines += outlines.map { outline in
            func text(_ value: String?) -> String { value.map { "\"\(cEscape($0))\"" } ?? "NULL" }
            return "    {\(text(outline.name)), \(text(outline.superclass)), \(text(outline.interfaces.map { $0 + ";" }.joined())), "
                + "\(text(outline.enclosing)), \(outline.modifiers)\(outline.isAnnotated ? " | SPACEBOUND_ANNOTATED" : "")},"
        }
        lines.append("};")
    }
    if let release {
        let texts = [
            release.javaVersion, release.javaRuntimeVersion, release.javaVersionDate, release.implementor,
            release.implementorVersion,
        ].map { "\"\(cEscape($0))\"" }
        let flags = [messages.execSaysErrorEquals, messages.viewAccessUnnamed, messages.viewHeapPlainOnly, messages.numberMessageKeepsBlanks].map { $0 ? "1" : "0" }
        lines.append("static const spacebound_java_release_t java_release = {\((texts + flags).joined(separator: ", "))};")
    }
    let beforeMain = lines.count
    lines += [
        "int main(int argc, char **argv) {",
        "    spacebound_gc_start();",
    ]
    if !registrationSymbols.isEmpty {
        lines.append("    spacebound_keep_registrations(sb_keep_registrations, \(registrationSymbols.count));")
    }
    if release != nil { lines.append("    spacebound_set_java_release(&java_release);") }
    if springAot { lines.append("    spacebound_set_image_property(\"spring.aot.enabled\", \"true\");") }
    if generics { lines.append("    spacebound_register_generics(&generics);") }
    if charsets {
        let all = converters + [otherCharsets ? finder : "NULL"]
        lines.append("    spacebound_register_charsets(\(all.joined(separator: ", ")));")
    }
    if context.hasMemberClasses { lines.append("    spacebound_register_members();") }
    if context.hasCallClasses { lines.append("    spacebound_register_calls();") }
    lines += sharedPackages.map {
        "    spacebound_share_package(\"\(cEscape($0.module))\", \"\(cEscape($0.package))\", \($0.isOpen ? 1 : 0));"
    }
    if !outlines.isEmpty {
        lines.append("    spacebound_register_outlines(outlines, sizeof(outlines) / sizeof(outlines[0]));")
    }
    if !resources.entries.isEmpty {
        lines.append(
            "    spacebound_register_resources(resources, sizeof(resources) / sizeof(resources[0]), spacebound_resource_data);")
    }
    lines += [
        "    spacebound_set_virtual_slots(\(slot("toString", "()Ljava/lang/String;")), \(slot("equals", "(Ljava/lang/Object;)Z")), \(slot("hashCode", "()I")), \(slot("compareTo", "(Ljava/lang/Object;)I")));",
        "    spacebound_slot_run = \(slot("run", "()V"));",
        "    spacebound_slot_uncaught = \(slot("uncaughtException", "(Ljava/lang/Thread;Ljava/lang/Throwable;)V"));",
        "    spacebound_slot_finalize = \(slot("finalize", "()V"));",
        "    spacebound_set_throwable_slots(\(slot("getMessage", "()Ljava/lang/String;")), \(slot("getLocalizedMessage", "()Ljava/lang/String;")), \(slot("getCause", "()Ljava/lang/Throwable;")), \(slot("fillInStackTrace", "()Ljava/lang/Throwable;")));",
    ]
    if let library {
        // A library has no `main`, and a function that does what stands between
        // the start of the collector and here.
        let setup = Array(lines[(beforeMain + 2)...])
        return (lines[..<beforeMain] + exportedFunctions(
            exports, module: "C" + library.name, setup: setup,
            guardOf: { initGuardClass(for: $0.className, context: context).map(mangleGuard) },
            symbolOf: {
                mangleMethod(className: $0.className, name: $0.name, descriptor: $0.descriptor)
            })).joined(separator: "\n") + "\n"
    }
    if let descriptorGuard {
        lines += [
            "    \(descriptorGuard)();",
            "    if (spacebound_has_pending()) { spacebound_report(); spacebound_main_ended(); return 1; }",
        ]
    }
    if let mainGuard {
        lines += [
            "    \(mainGuard)();",
            "    if (spacebound_has_pending()) { spacebound_report(); spacebound_main_ended(); return 1; }",
        ]
    }
    lines += [
        "    \(mainMangled)(spacebound_main_args(argc, argv));",
        "    if (spacebound_has_pending()) { spacebound_report(); spacebound_main_ended(); return 1; }",
        "    spacebound_main_ended();",
        "    return 0;",
    ]
    lines.append("}")
    return lines.joined(separator: "\n") + "\n"
}

private func materializeMainClass(
    _ binary: String, universe: inout Universe, workingClasses: inout [String: ClassFile]
) throws -> ClassFile? {
    if let existing = workingClasses[binary] { return existing }
    if let catalog = universe.lazyCatalog, catalog.contains(binary: binary) {
        try catalog.load(binary: binary)
        if let loaded = catalog.snapshot()[binary] {
            workingClasses[binary] = loaded
            if !universe.libNames.contains(binary) {
                universe.app[binary] = loaded
            }
            universe.all[binary] = loaded
            return loaded
        }
    }
    return nil
}

private func resolveMain(
    request: BuildRequest, universe: inout Universe, workingClasses: inout [String: ClassFile]
) throws -> String {
    if let mainClass = request.mainClass {
        let binary = mainClass.replacingOccurrences(of: ".", with: "/")
        guard let classFile = try materializeMainClass(binary, universe: &universe, workingClasses: &workingClasses) else {
            throw BuildError.noSuchClass(binary)
        }
        guard hasMain(classFile) else {
            throw BuildError.noMainMethod(binary)
        }
        return binary
    }
    var sawManifestMain = false
    for input in request.inputs where input.hasSuffix(".jar") || input.hasSuffix(".zip") {
        // Spring Boot fat jars name the dynamic launcher as Main-Class; the
        // launcher performs runtime class loading Spacebound cannot compile.
        // Start-Class is the application entry and the right AOT root.
        for key in ["Start-Class", "Main-Class"] {
            if let fromManifest = readManifestEntry(jar: input, key: key) {
                sawManifestMain = true
                if let classFile = try materializeMainClass(
                    fromManifest, universe: &universe, workingClasses: &workingClasses),
                    hasMain(classFile)
                {
                    return fromManifest
                }
            }
        }
    }
    let candidates = universe.loadOrder.filter {
        guard let classFile = workingClasses[$0] ?? universe.app[$0] else { return false }
        return hasMain(classFile)
    }
    if candidates.count == 1 {
        return candidates[0]
    }
    if candidates.isEmpty {
        let allJars = !request.inputs.isEmpty && request.inputs.allSatisfy {
            $0.hasSuffix(".jar") || $0.hasSuffix(".zip")
        }
        if allJars && !sawManifestMain {
            throw BuildError.noMainManifest
        }
        throw BuildError.noMainClass
    }
    throw BuildError.ambiguousMain(candidates.map { dotted($0) })
}

private func hasMain(_ classFile: ClassFile) -> Bool {
    classFile.methods.contains {
        $0.name == "main" && $0.descriptor == "([Ljava/lang/String;)V"
            && $0.accessFlags & 0x0008 != 0 && $0.accessFlags & 0x0001 != 0
    }
}

private func readManifestEntry(jar: String, key: String) -> String? {
    mainAttributes(jar)[key]?.replacingOccurrences(of: ".", with: "/")
}

/// The main section of the manifest of a jar.
func mainAttributes(_ jar: String) -> [String: String] {
    guard let archive = try? Archive(url: URL(fileURLWithPath: jar), accessMode: .read) else { return [:] }
    return (try? ClassSource.manifest(of: archive)) ?? [:]
}



private func summaryStats(_ summaries: [MethodRef: Summary]) -> [String: Any] {
    let all = summaries.values
    return [
        "methods": all.count,
        "no_unknown_code": all.count { !$0.runsUnknownCode },
        "no_throw": all.count { !$0.mayThrow },
        "no_heap_write": all.count { !$0.writesHeap },
    ]
}

/// One line for each method, in order.
private func summaryLog(_ summaries: [MethodRef: Summary]) -> String {
    summaries.map { method, summary in
        var parts = ["size=\(summary.size)"]
        for (name, set) in [("escapes", summary.escapes), ("returns", summary.returns), ("locks", summary.locks)]
        where !set.isEmpty {
            parts.append("\(name)=\(set.sorted().map(String.init).joined(separator: ","))")
        }
        for (name, holds) in [
            ("throws", summary.mayThrow), ("writes", summary.writesHeap), ("allocates", summary.allocates),
            ("unknown", summary.runsUnknownCode),
        ] where holds {
            parts.append(name)
        }
        return "java-ir: summary \(method.className).\(method.name)\(method.descriptor) \(parts.joined(separator: " "))\n"
    }.sorted().joined()
}

/// Time spent in something that threads do.
private final class Elapsed: @unchecked Sendable {
    private let lock = NSLock()
    private var total = 0.0

    var seconds: Double { lock.withLock { total } }

    func add(since started: Date) {
        let spent = Date().timeIntervalSince(started)
        lock.withLock { total += spent }
    }

    func measure<T>(_ body: () throws -> T) rethrows -> T {
        let started = Date()
        defer { add(since: started) }
        return try body()
    }
}
