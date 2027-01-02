import ArgumentParser
import ClassFile
import Driver
import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// Exit statuses per plan: 0 success, 1 compile error, 2 usage error.

struct SpaceboundCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "spacebound",
        abstract: "Ahead-of-time JVM bytecode to native compiler.",
        subcommands: [
            Build.self, Watch.self, SwiftLibraryCommand.self, Lib.self, PackCommand.self,
            JdkInventory.self, CacheCommand.self, Clean.self, Dump.self, Version.self,
        ]
    )
}

struct ClangOption: ParsableArguments {
    @Option(name: .customLong("clang"), help: "Path to the Clang that compiles the C runtime and links (default: first clang on PATH).")
    var clang: String?
}


/// Locate the SwiftPM resource bundle without touching `Bundle.module`: its
/// generated accessor calls `fatalError` when the bundle is missing.
func runtimeDirectory() throws -> String {
    // SwiftPM names the bundle differently on Linux.
    #if os(macOS)
    let bundleName = "spacebound_spacebound.bundle"
    #else
    let bundleName = "spacebound_spacebound.resources"
    #endif
    var candidates: [URL] = []
    let environment = ProcessInfo.processInfo.environment
    if let override = environment["PACKAGE_RESOURCE_BUNDLE_PATH"]
        ?? environment["PACKAGE_RESOURCE_BUNDLE_URL"]
    {
        candidates.append(URL(fileURLWithPath: override))
    }
    if let resource = Bundle.main.resourceURL { candidates.append(resource) }
    candidates.append(Bundle.main.bundleURL)
    let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    candidates.append(executable.deletingLastPathComponent())
    for base in candidates {
        let bundleURL = base.appendingPathComponent(bundleName)
        guard let bundle = Bundle(url: bundleURL),
            let runtime = bundle.url(forResource: "runtime", withExtension: nil),
            ["spacebound_runtime.c", "manifest.json"].allSatisfy({
                FileManager.default.fileExists(atPath: runtime.appendingPathComponent($0).path)
            })
        else { continue }
        return runtime.path
    }
    throw BuildError.io(
        "cannot find the Spacebound runtime next to \(executable.path); expected \(bundleName)/runtime")
}

struct CacheOptions: ParsableArguments {
    @Option(
        name: .customLong("cache-dir"),
        help: "Compilation cache directory (default: SPACEBOUND_CACHE_DIR, or spacebound in the user's cache directory).")
    var cacheDir: String?
    @Flag(name: .customLong("no-cache"), help: "Compile everything again, and keep nothing for the next build.")
    var noCache: Bool = false

    var directory: String? { cacheDirectory(explicit: cacheDir, disabled: noCache) }

    func validate() throws {
        _ = try validatedCacheDirectory(cacheDir)
        if noCache, cacheDir != nil {
            throw ValidationError("--no-cache and --cache-dir exclude each other")
        }
    }
}

struct OptimizationOption: ParsableArguments {
    @Option(
        name: [.customShort("O", allowingJoined: true), .customLong("opt-level")],
        help: "Clang optimization level: 0 or 2. Defaults to 0 (2 with --release). Overrides the profile default. Joins as -O2."
    )
    var level: OptimizationChoice?

    var explicitLevel: OptimizationLevel? { level?.mode }
}

struct PlatformSourceOption: ParsableArguments {
    @Option(
        name: .customLong("platform-source"),
        help: "Where the JDK's classes come from: auto (default: lib/modules, or jmods if there is none it reads), jimage or jmod.")
    var platformSource: PlatformSourceChoice = .auto

    var source: PlatformSource { PlatformSource(rawValue: platformSource.rawValue)! }
}

enum PlatformSourceChoice: String, ExpressibleByArgument, CaseIterable {
    case auto, jimage, jmod
}

enum ResourceModeChoice: String, ExpressibleByArgument, CaseIterable {
    case compatible, compact

    var mode: ResourceMode {
        switch self {
        case .compatible: return .compatible
        case .compact: return .compact
        }
    }
}

func requireExperimentalReflection(_ mode: ReflectionMode?, allowed: Bool) throws {
    if let mode, mode.isExperimental, !allowed {
        throw ValidationError(
            "--reflection=\(mode.rawValue) is experimental: pass --experimental-reflection too, "
                + "or use --reflection=app")
    }
}

struct BuildOptions: ParsableArguments {
    @Option(name: .shortAndLong, help: "Output executable path.")
    var output: String = "a.out"
    @Option(name: .customLong("main-class"), help: "Entry point class (default: manifest Main-Class).")
    var mainClass: String?
    @Option(name: .customLong("lib"), help: "Precompiled library metadata (.sbmeta). May repeat.")
    var libs: [String] = []
    @Option(name: .customLong("pack"), help: "Dependency pack name or path. May repeat.")
    var packs: [String] = []
    @Option(name: .shortAndLong, help: "Maximum parallel codegen/Clang workers.")
    var jobs: Int?
    @Flag(name: .shortAndLong, help: "Verbose progress.")
    var verbose: Bool = false
    @Option(help: "Print the calls that bring a method, such as java.util.HashMap.put, or a class into the program (repeatable).")
    var why: [String] = []
    @Option(name: .customLong("stats-json"), help: "Write build stats JSON to this file.")
    var statsJson: String?
    @Flag(
        name: .customLong("verify-module-index"),
        help: "Regenerate every module and fail if a reused object would differ (also SPACEBOUND_VERIFY_MODULE_INDEX)."
    )
    var verifyModuleIndex: Bool = false
    @Option(name: .customLong("emit-ir"), help: "Write the LLVM IR of every module to this directory.")
    var emitIR: String?
    @Flag(
        name: .customLong("verify-reachability"),
        help: "Run reachability incrementally and fresh, and fail if the results differ (also SPACEBOUND_VERIFY_REACHABILITY)."
    )
    var verifyReachability: Bool = false
    @Option(name: .customLong("inventory"), help: "Diagnostic sweep: full (default) or fail-fast.")
    var inventory: BuildInventory = .full
    @Option(name: .customLong("target"), help: "Target triple for generated code (default: the host Clang target).")
    var target: String?
    @OptionGroup var platformOption: PlatformSourceOption
    @Option(name: .customLong("jdk"), help: "JAVA_HOME of the pinned OpenJDK for --admit and default JDK slices.")
    var jdk: String?
    @Option(name: .customLong("admit"), help: "Extra class to compile from java.base (binary or dotted). May repeat.")
    var admit: [String] = []
    @Flag(
        name: .customLong("no-default-jdk"),
        help: "Do not admit the built-in OpenJDK slice (e.g. java.util.ArrayList) on this build."
    )
    var noDefaultJDK: Bool = false
    @Option(name: .customLong("reflection"), help: "Reflection mode: minimal (default), app (the input with the main class), or the experimental inferred (framework and bytecode rules) and full.")
    var reflection: ReflectionOption?
    @Option(name: .customLong("spring-aot"), help: "Start from what Spring generated ahead of time: auto (default, when the inputs have it), enabled (fail without it) or disabled.")
    var springAot: SpringAotOption = .auto
    @Option(
        name: .customLong("resource-mode"),
        help: "Resource retention: compatible (default, preserve existing behavior) or compact (opt-in closed-world selection and compact storage).")
    var resourceMode: ResourceModeChoice = .compatible
    @Flag(name: .customLong("reflection-strict"), help: "With --reflection=inferred, reject unresolved reflection sites instead of applying a bounded fallback.")
    var reflectionStrict: Bool = false
    @Flag(
        name: .customLong("experimental-reflection"),
        help: "Allow the experimental modes --reflection=inferred and full.")
    var experimentalReflection: Bool = false
    @Option(
        name: .customLong("reflection-config"),
        help: "A directory with reachability metadata that the inputs do not have (repeatable).")
    var reflectionConfig: [String] = []
    @Option(
        name: .customLong("missing-classes"),
        help: "Classes no input provides: error (default) or runtime (throw NoClassDefFoundError when used)."
    )
    var missingClasses: MissingClassesOption?
    @Flag(
        name: .customLong("spring-classes"),
        help: "Run Spring on the JVM during the build, to make its subclasses of configuration classes and beans."
    )
    var springClasses: Bool = false
    @Option(
        name: .customLong("add-opens"),
        help: "Let the program open members of this package of the JDK by reflection: MODULE/PACKAGE=ALL-UNNAMED (repeatable).")
    var addOpens: [String] = []
    @Option(
        name: .customLong("add-exports"),
        help: "Let the program call public members of this package of the JDK by reflection: MODULE/PACKAGE=ALL-UNNAMED (repeatable).")
    var addExports: [String] = []
    @Flag(help: "Make a program that appends each method it runs to the file SPACEBOUND_COVERAGE names. For tests: it is slow.")
    var coverage: Bool = false

    @Flag(
        name: .customLong("java-ir"), inversion: .prefixedNo,
        help: "Compile the methods that the optimization IR covers through it (default: with -O2, not with -O0).")
    var javaIR: Bool?
    @Flag(
        name: .customLong("dev"),
        help: "Development profile: fast iterative native builds (heap objects, no whole-program stack-allocation pass; -O0 unless -O overrides)."
    )
    var dev = false
    @Flag(
        name: .customLong("release"),
        help: "Release profile: optimized native executable for deployment (-O2 unless -O overrides)."
    )
    var release = false

    @OptionGroup var cacheOptions: CacheOptions
    @OptionGroup var optimizationOption: OptimizationOption
    @OptionGroup var clangOption: ClangOption

    func validate() throws {
        if let jobs, jobs < 1 {
            throw ValidationError("-j must be at least 1")
        }
        if reflectionStrict && reflection != .inferred {
            throw ValidationError("--reflection-strict requires --reflection=inferred")
        }
        try requireExperimentalReflection(reflection?.mode, allowed: experimentalReflection)
        if dev && release {
            throw ValidationError("--dev and --release cannot be combined")
        }
        _ = try sharedPackages()
    }

    private func sharedPackages() throws -> [SharedPackage] {
        try [(addExports, false), (addOpens, true)].flatMap { texts, isOpen in
            try texts.map { text in
                guard let package = SharedPackage(text, isOpen: isOpen) else {
                    throw ValidationError("'\(text)' is not MODULE/PACKAGE=ALL-UNNAMED")
                }
                return package
            }
        }
    }

    private var profile: CompilationProfile {
        if dev { return .development }
        if release { return .release }
        return .standard
    }

    func makeRequest(inputs: [String], runtimeDir: String) -> BuildRequest {
        let selectedProfile = profile
        var request = BuildRequest(
            output: output,
            mainClass: mainClass,
            libs: libs,
            cacheDir: cacheOptions.directory,
            jobs: jobs,
            clang: clangOption.clang,
            verbose: verbose,
            statsJson: statsJson,
            runtimeDir: runtimeDir,
            inputs: inputs,
            inventory: inventory.mode,
            jdkHome: jdk,
            admits: admit,
            defaultJDKAdmits: !noDefaultJDK,
            reflection: reflection?.mode ?? .minimal, reflectionStrict: reflectionStrict,
            optimization: optimizationOption.explicitLevel ?? selectedProfile.defaultOptimization,
            missingClasses: missingClasses?.mode ?? .error,
            springClasses: springClasses,
            recordsCoverage: coverage,
            // `validate` has refused the others.
            sharedPackages: (try? sharedPackages()) ?? [], why: why,
            verifyModuleIndex: verifyModuleIndex, emitIR: emitIR,
            verifyReachability: verifyReachability,
            javaIR: javaIR,
            profile: selectedProfile,
            packs: packs,
            targetTriple: target,
            resourceMode: resourceMode.mode)
        request.platformSource = platformOption.source
        request.reflectionConfig = reflectionConfig
        request.springAot = springAot.mode
        request.reflectionGiven = reflection != nil
        request.missingClassesGiven = missingClasses != nil
        return request
    }
}

struct Build: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Compile a JAR or class directory to a native executable.")

    @OptionGroup var options: BuildOptions
    @Argument(help: "JAR file(s) or class directorie(s) to compile.")
    var inputs: [String] = []

    func validate() throws {
        if inputs.isEmpty {
            throw ValidationError("need at least one input JAR or directory")
        }
        try options.validate()
    }

    func run() throws {
        let runtimeDir = try runtimeDirectory()
        try runBuild(options.makeRequest(inputs: inputs, runtimeDir: runtimeDir))
    }
}

struct SwiftLibraryCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "swift",
        abstract: "Compile Java classes to a Swift package with a static library.",
        discussion: """
            Example: spacebound swift --name Greetings --export com.example.Greeter greeter.jar
            An app then has .package(path: "Greetings") and calls try Greeter("Ada").hello().
            """)

    @Option(name: .shortAndLong, help: "Name of the package and of the module that Swift imports.")
    var name: String
    @Option(
        help: "Class or member for Swift: com.example.Text, com.example.Text.trim, com.example.Text.new for its constructors, or with a descriptor for one overload (repeatable).")
    var export: [String] = []
    @Option(name: .shortAndLong, help: "Directory of the package (default: the name).")
    var output: String?
    @Option(name: .shortAndLong, help: "Maximum parallel codegen/Clang workers.")
    var jobs: Int?
    @Flag(name: .shortAndLong, help: "Verbose progress.")
    var verbose: Bool = false
    @Option(name: .customLong("stats-json"), help: "Write build stats JSON to this file.")
    var statsJson: String?
    @Option(name: .customLong("lib"), help: "Precompiled library metadata (.sbmeta). May repeat.")
    var libs: [String] = []
    @Option(name: .customLong("target"), help: "Target triple for the library (repeatable; default: macOS deployment target of the host).")
    var targets: [String] = []
    @Flag(name: .customLong("universal"), help: "Build arm64 and x86_64 macOS slices into one XCFramework.")
    var universal: Bool = false
    @Flag(name: .customLong("ios"), help: "Build iOS device and simulator slices into one XCFramework.")
    var ios: Bool = false
    @OptionGroup var platformOption: PlatformSourceOption
    @Option(name: .customLong("jdk"), help: "JAVA_HOME of the pinned OpenJDK.")
    var jdk: String?
    @Flag(name: .customLong("no-default-jdk"), help: "Do not admit the built-in OpenJDK slice on this build.")
    var noDefaultJDK: Bool = false
    @Option(name: .customLong("reflection"), help: "Reflection mode: minimal (default), app, or the experimental inferred and full.")
    var reflection: ReflectionOption = .minimal
    @Option(
        name: .customLong("missing-classes"),
        help: "Classes no input provides: error (default) or runtime (throw NoClassDefFoundError when used)."
    )
    var missingClasses: MissingClassesOption = .error
    @Argument(help: "JAR file(s) or class directorie(s) to compile.")
    var inputs: [String] = []

    @OptionGroup var cacheOptions: CacheOptions
    @OptionGroup var optimizationOption: OptimizationOption
    @OptionGroup var clangOption: ClangOption

    private var resolvedSwiftTargets: [String] {
        var result = targets
        if universal {
            for target in ["arm64-apple-macosx26.0", "x86_64-apple-macosx26.0"] where !result.contains(target) {
                result.append(target)
            }
        }
        if ios {
            for target in [
                "arm64-apple-ios16.0", "arm64-apple-ios16.0-simulator", "x86_64-apple-ios16.0-simulator",
            ] where !result.contains(target) {
                result.append(target)
            }
        }
        return result
    }

    func validate() throws {
        if let jobs, jobs < 1 {
            throw ValidationError("-j must be at least 1")
        }
        if inputs.isEmpty && libs.isEmpty {
            throw ValidationError("need at least one input JAR, directory, or --lib")
        }
        if export.isEmpty {
            throw ValidationError("need at least one --export: a class or a member that Swift uses")
        }
        guard name.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil else {
            throw ValidationError("--name must be a name that Swift can import: letters, digits and underscores")
        }
    }

    func run() throws {
        let runtimeDir = try runtimeDirectory()
        // `runBuild` puts the archive where the package has it.
        var request = BuildRequest(
            output: "", libs: libs, cacheDir: cacheOptions.directory, jobs: jobs, clang: clangOption.clang,
            verbose: verbose, statsJson: statsJson, runtimeDir: runtimeDir, inputs: inputs, jdkHome: jdk,
            defaultJDKAdmits: !noDefaultJDK, reflection: reflection.mode, optimization: optimizationOption.explicitLevel ?? .none,
            missingClasses: missingClasses.mode,
            swiftLibrary: SwiftLibrary(
                name: name, exports: export, directory: output ?? name,
                targets: resolvedSwiftTargets))
        request.platformSource = platformOption.source
        try runBuild(request)
    }
}

enum SpringAotOption: String, ExpressibleByArgument {
    case auto, enabled, disabled

    var mode: SpringAotMode { SpringAotMode(rawValue: rawValue)! }
}

enum MissingClassesOption: String, ExpressibleByArgument {
    case error
    case runtime

    var mode: MissingClassesMode {
        switch self {
        case .error: .error
        case .runtime: .runtime
        }
    }
}

enum BuildInventory: String, ExpressibleByArgument {
    case full
    case failFast = "fail-fast"

    var mode: BuildInventoryMode {
        switch self {
        case .full: .full
        case .failFast: .failFast
        }
    }
}

enum ReflectionOption: String, ExpressibleByArgument {
    case minimal
    case app
    case inferred
    case full

    var mode: ReflectionMode {
        switch self {
        case .minimal: .minimal
        case .app: .app
        case .inferred: .inferred
        case .full: .full
        }
    }
}

enum OptimizationChoice: String, ExpressibleByArgument {
    case none = "0"
    case speed = "2"

    var mode: OptimizationLevel {
        switch self {
        case .none: .none
        case .speed: .speed
        }
    }
}

struct Lib: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Precompile a JAR or class directory to an archive + .sbmeta.")

    @Option(name: .shortAndLong, help: "Archive name (without extension).")
    var name: String?
    @Option(name: .customLong("lib"), help: "Precompiled library metadata (.sbmeta) this library builds against. May repeat, dependents first.")
    var libs: [String] = []
    @Option(name: .customLong("pack"), help: "Dependency pack name or path this library builds against. May repeat.")
    var packs: [String] = []
    @Option(name: .customLong("include-class"), help: "Class whose metadata shell is kept even without a root. May repeat.")
    var includeClass: [String] = []
    @Option(name: .customLong("reflection"), help: "Reflection mode: minimal (default), app, or the experimental inferred and full.")
    var reflection: ReflectionOption = .minimal
    @Flag(name: .customLong("reflection-strict"), help: "With --reflection=inferred, reject unresolved reflection sites.")
    var reflectionStrict: Bool = false
    @Flag(
        name: .customLong("experimental-reflection"),
        help: "Allow the experimental modes --reflection=inferred and full.")
    var experimentalReflection: Bool = false
    @Option(
        name: .customLong("missing-classes"),
        help: "Classes no input provides: error (default) or runtime (throw NoClassDefFoundError when used)."
    )
    var missingClasses: MissingClassesOption = .error
    @Flag(name: .customLong("spring-classes"), help: "Run Spring on the JVM to make its subclasses of input classes.")
    var springClasses: Bool = false
    @Flag(name: .customLong("default-jdk"), help: "Admit the built-in OpenJDK default slice in addition to --admit.")
    var defaultJDK: Bool = false
    @Option(name: .shortAndLong, help: "Maximum parallel codegen/Clang workers.")
    var jobs: Int?
    @Flag(name: .shortAndLong, help: "Verbose progress.")
    var verbose: Bool = false
    @Option(name: .customLong("stats-json"), help: "Write library stats JSON to this file.")
    var statsJson: String?
    @OptionGroup var platformOption: PlatformSourceOption
    @Option(name: .customLong("jdk"), help: "JAVA_HOME of the pinned OpenJDK. Required with --admit.")
    var jdk: String?
    @Option(name: .customLong("admit"), help: "Class to compile from java.base (binary or dotted). May repeat.")
    var admit: [String] = []
    @Option(name: .customLong("root"), help: "Reachability root owner.name(descriptor). May repeat. Required with --admit.")
    var root: [String] = []
    @Option(name: .customLong("target"), help: "Target triple for the archive (default: the host Clang target).")
    var target: String?
    @Argument(help: "JAR file(s) or class directorie(s) to precompile.")
    var inputs: [String] = []

    @OptionGroup var cacheOptions: CacheOptions
    @OptionGroup var optimizationOption: OptimizationOption
    @OptionGroup var clangOption: ClangOption

    func validate() throws {
        if let jobs, jobs < 1 {
            throw ValidationError("-j must be at least 1")
        }
        if inputs.isEmpty && admit.isEmpty {
            throw ValidationError("need at least one input JAR or directory")
        }
        if !admit.isEmpty && jdk == nil {
            throw ValidationError("--jdk is required when --admit is set")
        }
        if (!admit.isEmpty || defaultJDK) && root.isEmpty && reflection != .full {
            throw ValidationError("--root is required when --admit is set")
        }
        if reflectionStrict && reflection != .inferred {
            throw ValidationError("--reflection-strict requires --reflection=inferred")
        }
        try requireExperimentalReflection(reflection.mode, allowed: experimentalReflection)
    }

    func run() throws {
        let runtimeDir = try runtimeDirectory()
        var request = LibRequest(
            name: name,
            libs: libs,
            packs: packs,
            cacheDir: cacheOptions.directory,
            jobs: jobs,
            clang: clangOption.clang,
            verbose: verbose,
            statsJson: statsJson,
            jdkHome: jdk,
            admits: admit,
            roots: root,
            runtimeDir: runtimeDir,
            inputs: inputs,
            optimization: optimizationOption.explicitLevel ?? .none,
            includeClasses: includeClass,
            reflection: reflection.mode,
            reflectionStrict: reflectionStrict,
            missingClasses: missingClasses.mode,
            springClasses: springClasses,
            defaultJDKAdmits: defaultJDK,
            targetTriple: target)
        request.platformSource = platformOption.source
        reflection.mode.experimentalWarning.map { FileHandle.standardError.write(Data($0.utf8)) }
        try runLib(request)
    }
}

struct PackCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "pack",
        abstract: "Create, inspect, and locate cached dependency packs.",
        subcommands: [
            PackCreate.self, PackList.self, PackShow.self, PackPath.self, PackClean.self,
        ],
        defaultSubcommand: PackList.self)
}

private func packCacheDirectory(_ explicit: String?) throws -> String {
    _ = try validatedCacheDirectory(explicit)
    let raw = explicit ?? defaultCacheDirectory()
    guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw BuildError.io("spacebound: --cache-dir must not be empty")
    }
    return URL(fileURLWithPath: raw, isDirectory: true).standardizedFileURL.path
}

private func writablePackCacheDirectory(_ explicit: String?) throws -> String {
    _ = try validatedCacheDirectory(explicit)
    guard let directory = cacheDirectory(explicit: explicit, disabled: false) else {
        throw BuildError.io(
            "spacebound: dependency packs need a writable cache directory (pass --cache-dir)")
    }
    return URL(fileURLWithPath: directory, isDirectory: true).standardizedFileURL.path
}

struct PackCreate: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "create",
        abstract: "Build a dependency pack into the cache from .class/.jar inputs or a project probe.")

    @Option(name: .shortAndLong, help: "Pack name.")
    var name: String
    @Option(name: .customLong("cache-dir"), help: "Cache directory for packs (default: SPACEBOUND_CACHE_DIR or the user's cache).")
    var cacheDir: String?
    @Option(name: .customLong("lib"), help: "Upstream library metadata (.sbmeta) to include. May repeat.")
    var libs: [String] = []
    @Option(name: .customLong("pack"), help: "Upstream dependency pack name or path. May repeat.")
    var packs: [String] = []
    @Option(name: .customLong("from-project"), help: "Project input (classes/JAR) used to probe the reachable dependency roots. May repeat.")
    var fromProject: [String] = []
    @Option(name: .customLong("main-class"), help: "Entry point class for --from-project probing.")
    var mainClass: String?
    @OptionGroup var platformOption: PlatformSourceOption
    @Option(name: .customLong("jdk"), help: "JAVA_HOME of the pinned OpenJDK.")
    var jdk: String?
    @Option(name: .customLong("admit"), help: "Class to compile from the OpenJDK. May repeat.")
    var admit: [String] = []
    @Option(name: .customLong("root"), help: "Reachability root owner.name(descriptor). May repeat.")
    var root: [String] = []
    @Option(name: .customLong("include-class"), help: "Class whose metadata shell is always kept. May repeat.")
    var includeClass: [String] = []
    @Option(name: .customLong("reflection"), help: "Reflection mode: minimal (default), app, or the experimental inferred and full.")
    var reflection: ReflectionOption = .minimal
    @Flag(name: .customLong("reflection-strict"), help: "With --reflection=inferred, reject unresolved reflection sites.")
    var reflectionStrict: Bool = false
    @Flag(
        name: .customLong("experimental-reflection"),
        help: "Allow the experimental modes --reflection=inferred and full.")
    var experimentalReflection: Bool = false
    @Option(
        name: .customLong("missing-classes"),
        help: "Classes no input provides: error (default) or runtime."
    )
    var missingClasses: MissingClassesOption = .error
    @Flag(name: .customLong("spring-classes"), help: "Run Spring on the JVM during probing/precompilation.")
    var springClasses: Bool = false
    @Flag(name: .customLong("default-jdk"), help: "Admit the built-in OpenJDK default slice.")
    var defaultJDK: Bool = false
    @Flag(name: .customLong("no-default-jdk"), help: "Do not admit the built-in OpenJDK default slice.")
    var noDefaultJDK: Bool = false
    @Option(name: .shortAndLong, help: "Maximum parallel codegen/Clang workers.")
    var jobs: Int?
    @Flag(name: .shortAndLong, help: "Verbose progress.")
    var verbose: Bool = false
    @Option(name: .customLong("stats-json"), help: "Write pack creation stats JSON to this file.")
    var statsJson: String?
    @Argument(help: "Dependency JAR(s) or class directorie(s) to precompile into the pack.")
    var inputs: [String] = []

    @OptionGroup var optimizationOption: OptimizationOption
    @OptionGroup var clangOption: ClangOption

    func validate() throws {
        if let jobs, jobs < 1 {
            throw ValidationError("-j must be at least 1")
        }
        if defaultJDK && noDefaultJDK {
            throw ValidationError("--default-jdk and --no-default-jdk exclude each other")
        }
        if reflectionStrict && reflection != .inferred {
            throw ValidationError("--reflection-strict requires --reflection=inferred")
        }
        try requireExperimentalReflection(reflection.mode, allowed: experimentalReflection)
        if inputs.isEmpty && admit.isEmpty && fromProject.isEmpty && !defaultJDK && !noDefaultJDK {
            throw ValidationError("need at least one input JAR/directory, --from-project, or --admit")
        }
        _ = try validatedCacheDirectory(cacheDir)
    }

    func run() throws {
        let runtimeDir = try runtimeDirectory()
        let cache = try writablePackCacheDirectory(cacheDir)
        var request = PackCreateRequest(
            name: name,
            inputs: inputs,
            projectInputs: fromProject,
            mainClass: mainClass,
            libs: libs,
            packs: packs,
            cacheDir: cache,
            runtimeDir: runtimeDir,
            jdkHome: jdk,
            admits: admit,
            roots: root,
            includeClasses: includeClass,
            defaultJDKAdmits: noDefaultJDK ? false : (defaultJDK ? true : nil),
            reflection: reflection.mode,
            reflectionStrict: reflectionStrict,
            missingClasses: missingClasses.mode,
            springClasses: springClasses,
            optimization: optimizationOption.explicitLevel ?? .none,
            jobs: jobs,
            clang: clangOption.clang,
            verbose: verbose,
            statsJson: statsJson)
        request.platformSource = platformOption.source
        reflection.mode.experimentalWarning.map { FileHandle.standardError.write(Data($0.utf8)) }
        let outcome = try runPackCreate(request)
        let action = outcome.reused ? "reused" : "created"
        print("spacebound: \(action) dependency pack \(outcome.name) "
            + "(\(outcome.classes) classes, \(outcome.libraries) librar\(outcome.libraries == 1 ? "y" : "ies"))")
        print(outcome.path)
    }
}

struct PackList: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "list", abstract: "List dependency packs in the cache.")

    @Option(name: .customLong("cache-dir"), help: "Cache directory to inspect.")
    var cacheDir: String?
    @Flag(name: .customLong("json"), help: "Print the list as JSON.")
    var json: Bool = false

    func validate() throws {
        _ = try validatedCacheDirectory(cacheDir)
    }

    func run() throws {
        let cache = try packCacheDirectory(cacheDir)
        let packs = listDependencyPacks(cacheDir: cache)
        if json {
            try printPackJSON(packs)
            return
        }
        for pack in packs {
            print("\(pack.name)\t\(pack.key.prefix(12))\t\(pack.classes) classes\t\(pack.libraries.count) libraries")
        }
    }
}

struct PackShow: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "show", abstract: "Print a dependency pack manifest.")

    @Argument(help: "Pack name or path.")
    var target: String
    @Option(name: .customLong("cache-dir"), help: "Cache directory to inspect.")
    var cacheDir: String?
    @Flag(name: .customLong("json"), help: "Print the manifest as JSON.")
    var json: Bool = false

    func run() throws {
        let cache = try packCacheDirectory(cacheDir)
        let resolved = try resolvePackReference(target, cacheDir: cache)
        if json {
            try printPackJSON(resolved.meta)
            return
        }
        print("Pack: \(resolved.meta.name)")
        print("Key: \(resolved.meta.key)")
        print("Path: \(resolved.directory)")
        print("Target: \(resolved.meta.target)")
        print("Classes: \(resolved.meta.classes)")
        print("Libraries: \(resolved.meta.libraries.count)")
        for library in resolved.meta.libraries {
            print("  \(library.path) (\(library.classes) classes)")
        }
        print("Roots: \(resolved.meta.rootCount ?? resolved.meta.roots.count)")
    }
}

struct PackPath: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "path", abstract: "Print the directory of a dependency pack.")

    @Argument(help: "Pack name or path.")
    var target: String
    @Option(name: .customLong("cache-dir"), help: "Cache directory to inspect.")
    var cacheDir: String?

    func run() throws {
        let cache = try packCacheDirectory(cacheDir)
        let resolved = try resolvePackReference(target, cacheDir: cache)
        print(resolved.directory)
    }
}

struct PackClean: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "clean", abstract: "Remove cached dependency packs.")

    @Option(name: .customLong("cache-dir"), help: "Cache directory to clean.")
    var cacheDir: String?
    @Flag(name: .customLong("dry-run"), help: "Show what would be removed.")
    var dryRun: Bool = false
    @Flag(name: .customLong("force"), help: "Clean a directory without the cache marker (CACHEDIR.TAG) that holds other files too.")
    var force: Bool = false

    func run() throws {
        let cache = try packCacheDirectory(cacheDir)
        let root = URL(fileURLWithPath: cache, isDirectory: true).appendingPathComponent("packs")
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else {
            print("spacebound: no dependency packs at \(root.path)")
            return
        }
        try requireCacheDirectory(cache, force: force)
        let packs = listDependencyPacks(cacheDir: cache)
        if dryRun {
            print("spacebound: would remove \(packs.count) dependency pack(s) from \(root.path)")
            return
        }
        try fm.removeItem(at: root)
        print("spacebound: cleaned dependency packs at \(root.path)")
    }
}

private func printPackJSON<T: Encodable>(_ value: T) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(decoding: try encoder.encode(value), as: UTF8.self))
}

struct JdkInventory: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "jdk-inventory",
        abstract: "Inventory every class and method of a pinned OpenJDK."
    )

    @OptionGroup var platformOption: PlatformSourceOption
    @Option(name: .customLong("jdk"), help: "JAVA_HOME of the pinned OpenJDK.")
    var jdk: String?
    @Option(name: .customLong("stats-json"), help: "Write the inventory JSON to this file.")
    var statsJson: String?
    @Flag(
        name: .customLong("probe"),
        help: "Codegen concrete methods and record the first blocker. Without this, concrete methods are not_attempted."
    )
    var probe: Bool = false
    @Option(
        name: .customLong("module"),
        help: "Module to probe. May repeat. Requires --probe. Classification still covers every JMOD."
    )
    var modules: [String] = []

    @OptionGroup var clangOption: ClangOption

    func validate() throws {
        if jdk == nil {
            throw ValidationError("--jdk is required")
        }
        if !modules.isEmpty && !probe {
            throw ValidationError("--module requires --probe (classification always covers every module)")
        }
    }

    func run() throws {
        guard let jdk else {
            throw ValidationError("--jdk is required")
        }
        let runtimeDir = try runtimeDirectory()
        try runJDKInventory(InventoryRequest(
            jdkHome: jdk,
            statsJson: statsJson,
            modules: modules,
            probe: probe,
            clang: clangOption.clang,
            runtimeDir: runtimeDir,
            platformSource: platformOption.source))
    }
}

struct Clean: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Remove cached compilation artifacts (same as cache clean).")

    @Option(name: .customLong("cache-dir"), help: "Compilation cache directory to remove (default: the one builds use).")
    var cacheDir: String?
    @Flag(name: .customLong("force"), help: "Clean a directory without the cache marker (CACHEDIR.TAG) that holds other files too.")
    var force: Bool = false

    func validate() throws {
        _ = try validatedCacheDirectory(cacheDir)
    }

    func run() throws {
        let cacheDir = cacheDir ?? defaultCacheDirectory()
        if try cleanCache(cacheDir, force: force) {
            print("spacebound: cleaned \(cacheDir)")
        } else {
            print("spacebound: nothing to clean at \(cacheDir)")
        }
    }
}

struct Dump: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Dump class-file contents (small javap equivalent).")

    @Argument(help: "Class name, class file, or JAR to dump.")
    var target: String?

    func validate() throws {
        if target == nil {
            throw ValidationError("missing TARGET (a .class file, directory, or .jar)")
        }
    }

    func run() throws {
        guard let target else { return }
        for entry in try ClassSource.load(path: target) {
            let classFile = try ClassFile.parse(entry.data, source: entry.name)
            print(dump(classFile, source: entry.name))
        }
    }
}

struct Version: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Print Spacebound and toolchain versions.")

    @OptionGroup var clangOption: ClangOption

    func run() throws {
        let report = try probeToolchain(explicitClangPath: clangOption.clang)
        print("spacebound \(report.spaceboundVersion)")
        print("runtime ABI version: \(report.runtimeABIVersion)")
        print("swift: \(report.swiftVersion)")
        print("clang: \(report.clang.path)\(report.clang.fromExplicitFlag ? " (from --clang)" : "")")
        print("clang version: \(report.clangVersion)")
        print("target: \(report.targetTriple)")
    }
}

@main
struct Main {
    static func main() {
        // Bare `spacebound` with no subcommand is a usage error (exit 2),
        // not a help request: ArgumentParser would otherwise print the
        // overview and exit 0.
        if CommandLine.arguments.dropFirst().isEmpty {
            FileHandle.standardError.write(Data("spacebound: missing subcommand (try --help)\n".utf8))
            exit(2)
        }
        do {
            var command = try SpaceboundCommand.parseAsRoot(nil)
            try command.run()
        } catch let error as ExitCode {
            // Thrown deliberately by stub subcommands, which already
            // printed their own message.
            exit(error.rawValue)
        } catch {
            if let buildError = error as? BuildError, case .cancelled(let signal) = buildError {
                exit(128 + signal)
            }
            let code = SpaceboundCommand.exitCode(for: error)
            let text = SpaceboundCommand.fullMessage(for: error)
            if code == .success {
                if !text.isEmpty {
                    print(text)
                }
                exit(0)
            }
            if !text.isEmpty {
                let suffixed = text.hasSuffix("\n") ? text : text + "\n"
                FileHandle.standardError.write(Data(suffixed.utf8))
            }
            let usageError: Bool
            if let buildError = error as? BuildError, case .usage = buildError {
                usageError = true
            } else {
                usageError = false
            }
            exit(usageError || code == .validationFailure ? 2 : 1)
        }
    }
}
