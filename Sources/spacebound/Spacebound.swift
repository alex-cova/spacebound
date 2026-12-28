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
        subcommands: [Build.self, SwiftLibraryCommand.self, Lib.self, JdkInventory.self, Clean.self, Dump.self, Version.self]
    )
}

struct ClangOption: ParsableArguments {
    @Option(name: .customLong("clang"), help: "Path to the Clang binary (default: first clang on PATH).")
    var clang: String?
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
        if noCache, cacheDir != nil {
            throw ValidationError("--no-cache and --cache-dir exclude each other")
        }
    }
}

struct OptimizationOption: ParsableArguments {
    @Option(
        name: [.customShort("O", allowingJoined: true), .customLong("opt-level")],
        help: "Clang optimization level: 0 (default) or 2. Joins as -O2."
    )
    var level: OptimizationChoice = .none
}

struct Build: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Compile a JAR or class directory to a native executable.")

    @Option(name: .shortAndLong, help: "Output executable path.")
    var output: String = "a.out"
    @Option(name: .customLong("main-class"), help: "Entry point class (default: manifest Main-Class).")
    var mainClass: String?
    @Option(name: .customLong("lib"), help: "Precompiled library metadata (.sbmeta). May repeat.")
    var libs: [String] = []
    @Option(name: .shortAndLong, help: "Maximum parallel Clang jobs.")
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
    @Option(name: .customLong("inventory"), help: "Diagnostic sweep: full (default) or fail-fast.")
    var inventory: BuildInventory = .full
    @Option(name: .customLong("jdk"), help: "JAVA_HOME of the pinned OpenJDK for --admit and default JDK slices.")
    var jdk: String?
    @Option(name: .customLong("admit"), help: "Extra class to compile from java.base (binary or dotted). May repeat.")
    var admit: [String] = []
    @Flag(
        name: .customLong("no-default-jdk"),
        help: "Do not admit the built-in OpenJDK slice (e.g. java.util.ArrayList) on this build."
    )
    var noDefaultJDK: Bool = false
    @Option(name: .customLong("reflection"), help: "Reflection mode: minimal (default), app (the input with the main class) or full.")
    var reflection: ReflectionOption = .minimal
    @Option(
        name: .customLong("missing-classes"),
        help: "Classes no input provides: error (default) or runtime (throw NoClassDefFoundError when used)."
    )
    var missingClasses: MissingClassesOption = .error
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
    @Argument(help: "JAR file(s) or class directorie(s) to compile.")
    var inputs: [String] = []

    @OptionGroup var cacheOptions: CacheOptions
    @OptionGroup var optimizationOption: OptimizationOption
    @OptionGroup var clangOption: ClangOption

    func run() throws {
        if inputs.isEmpty {
            throw ValidationError("need at least one input JAR or directory")
        }
        guard let runtimeDir = Bundle.module.url(forResource: "runtime", withExtension: nil)?.path else {
            throw ExitCode(1)
        }
        let sharedPackages = try [(addExports, false), (addOpens, true)].flatMap { texts, isOpen in
            try texts.map { text in
                guard let package = SharedPackage(text, isOpen: isOpen) else {
                    throw ValidationError("'\(text)' is not MODULE/PACKAGE=ALL-UNNAMED")
                }
                return package
            }
        }
        try runBuild(BuildRequest(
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
            reflection: reflection.mode,
            optimization: optimizationOption.level.mode,
            missingClasses: missingClasses.mode,
            springClasses: springClasses,
            recordsCoverage: coverage, sharedPackages: sharedPackages, why: why,
            verifyModuleIndex: verifyModuleIndex))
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
    @Option(name: .shortAndLong, help: "Maximum parallel Clang jobs.")
    var jobs: Int?
    @Flag(name: .shortAndLong, help: "Verbose progress.")
    var verbose: Bool = false
    @Option(name: .customLong("stats-json"), help: "Write build stats JSON to this file.")
    var statsJson: String?
    @Option(name: .customLong("jdk"), help: "JAVA_HOME of the pinned OpenJDK.")
    var jdk: String?
    @Flag(name: .customLong("no-default-jdk"), help: "Do not admit the built-in OpenJDK slice on this build.")
    var noDefaultJDK: Bool = false
    @Option(name: .customLong("reflection"), help: "Reflection mode: minimal (default), app or full.")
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

    func validate() throws {
        if inputs.isEmpty {
            throw ValidationError("need at least one input JAR or directory")
        }
        if export.isEmpty {
            throw ValidationError("need at least one --export: a class or a member that Swift uses")
        }
        guard name.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil else {
            throw ValidationError("--name must be a name that Swift can import: letters, digits and underscores")
        }
    }

    func run() throws {
        guard let runtimeDir = Bundle.module.url(forResource: "runtime", withExtension: nil)?.path else {
            throw ExitCode(1)
        }
        // `runBuild` puts the archive where the package has it.
        try runBuild(BuildRequest(
            output: "", cacheDir: cacheOptions.directory, jobs: jobs, clang: clangOption.clang, verbose: verbose,
            statsJson: statsJson, runtimeDir: runtimeDir, inputs: inputs, jdkHome: jdk,
            defaultJDKAdmits: !noDefaultJDK, reflection: reflection.mode, optimization: optimizationOption.level.mode,
            missingClasses: missingClasses.mode,
            swiftLibrary: SwiftLibrary(name: name, exports: export, directory: output ?? name)))
    }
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
    case full

    var mode: ReflectionMode {
        switch self {
        case .minimal: .minimal
        case .app: .app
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
    @Option(name: .shortAndLong, help: "Maximum parallel Clang jobs.")
    var jobs: Int?
    @Flag(name: .shortAndLong, help: "Verbose progress.")
    var verbose: Bool = false
    @Option(name: .customLong("stats-json"), help: "Write library stats JSON to this file.")
    var statsJson: String?
    @Option(name: .customLong("jdk"), help: "JAVA_HOME of the pinned OpenJDK. Required with --admit.")
    var jdk: String?
    @Option(name: .customLong("admit"), help: "Class to compile from java.base (binary or dotted). May repeat.")
    var admit: [String] = []
    @Option(name: .customLong("root"), help: "Reachability root owner.name(descriptor). May repeat. Required with --admit.")
    var root: [String] = []
    @Argument(help: "JAR file(s) or class directorie(s) to precompile.")
    var inputs: [String] = []

    @OptionGroup var cacheOptions: CacheOptions
    @OptionGroup var optimizationOption: OptimizationOption
    @OptionGroup var clangOption: ClangOption

    func run() throws {
        if inputs.isEmpty && admit.isEmpty {
            throw ValidationError("need at least one input JAR or directory")
        }
        if !admit.isEmpty && jdk == nil {
            throw ValidationError("--jdk is required when --admit is set")
        }
        if !admit.isEmpty && root.isEmpty {
            throw ValidationError("--root is required when --admit is set")
        }
        guard let runtimeDir = Bundle.module.url(forResource: "runtime", withExtension: nil)?.path else {
            throw ExitCode(1)
        }
        try runLib(LibRequest(
            name: name,
            libs: libs,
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
            optimization: optimizationOption.level.mode))
    }
}

struct JdkInventory: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "jdk-inventory",
        abstract: "Inventory every class and method in a pinned OpenJDK's JMODs."
    )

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

    func run() throws {
        guard let jdk else {
            throw ValidationError("--jdk is required")
        }
        if !modules.isEmpty && !probe {
            throw ValidationError("--module requires --probe (classification always covers every JMOD)")
        }
        guard let runtimeDir = Bundle.module.url(forResource: "runtime", withExtension: nil)?.path else {
            throw ExitCode(1)
        }
        try runJDKInventory(InventoryRequest(
            jdkHome: jdk,
            statsJson: statsJson,
            modules: modules,
            probe: probe,
            clang: clangOption.clang,
            runtimeDir: runtimeDir))
    }
}

struct Clean: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Remove cached compilation artifacts.")

    @Option(name: .customLong("cache-dir"), help: "Compilation cache directory to remove (default: the one builds use).")
    var cacheDir: String?

    func run() throws {
        let cacheDir = cacheDir ?? defaultCacheDirectory()
        if try cleanCache(cacheDir) {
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

    func run() throws {
        guard let target else {
            throw ValidationError("missing TARGET (a .class file, directory, or .jar)")
        }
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
            // Plan exit codes: 2 for usage errors, 1 for everything else.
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
            exit(code == .validationFailure ? 2 : 1)
        }
    }
}
