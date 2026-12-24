import Cache
import ClassFile
import Codegen
import Analysis
import Foundation

/// All inputs `spacebound lib` needs. With no roots, every coded method of
/// the inputs is compiled. With `--root`, only the closure of those
/// methods is compiled. `--admit` pulls selected classes out of a pinned
/// OpenJDK `java.base` before that closure is computed.
public struct LibRequest: Sendable {
    public var name: String?
    public var libs: [String]
    public var cacheDir: String?
    public var jobs: Int?
    public var clang: String?
    public var verbose: Bool
    public var statsJson: String?
    public var jdkHome: String?
    public var admits: [String]
    public var roots: [String]
    public var runtimeDir: String
    public var inputs: [String]
    public var optimization: OptimizationLevel

    public init(
        name: String? = nil, libs: [String] = [],
        cacheDir: String? = nil, jobs: Int? = nil, clang: String? = nil,
        verbose: Bool = false, statsJson: String? = nil, jdkHome: String? = nil,
        admits: [String] = [], roots: [String] = [],
        runtimeDir: String, inputs: [String], optimization: OptimizationLevel = .none
    ) {
        self.name = name
        self.libs = libs
        self.cacheDir = cacheDir
        self.jobs = jobs
        self.clang = clang
        self.verbose = verbose
        self.statsJson = statsJson
        self.jdkHome = jdkHome
        self.admits = admits
        self.roots = roots
        self.runtimeDir = runtimeDir
        self.inputs = inputs
        self.optimization = optimization
    }
}

/// Precompile inputs to a static archive plus `.sbmeta` metadata.
/// Fails with aggregated diagnostics when any method cannot compile.
public func runLib(_ request: LibRequest) throws {
    let started = Date()
    if request.inputs.isEmpty && request.admits.isEmpty {
        throw BuildError.noInputs
    }
    if !request.admits.isEmpty && request.roots.isEmpty {
        throw BuildError.io("spacebound: --root is required when --admit is set")
    }
    let jobs = max(1, request.jobs ?? ProcessInfo.processInfo.activeProcessorCount)

    let clang = try Clang.resolve(explicitPath: request.clang)
    let report = try probeBuildToolchain(explicitClangPath: request.clang)
    var universe = try prepareUniverse(
        inputs: request.inputs, libs: request.libs, verbose: request.verbose,
        target: report.targetTriple)
    let admission = try admitJDKClasses(
        javaHome: request.jdkHome, names: request.admits, into: &universe)
    let hasClassInputs = !universe.app.isEmpty || (universe.indexedClassCount ?? 0) > 0
    if !hasClassInputs {
        throw BuildError.io("no classes found in \(request.inputs.joined(separator: ", "))")
    }
    if request.verbose, let admission {
        let version = admission.release.javaRuntimeVersion
        print("spacebound: openjdk \(version.isEmpty ? admission.release.javaHome : version)")
    }

    let parsedRoots = try request.roots.map(parseRootSpecifier)
    let rooted = !parsedRoots.isEmpty
    try requireRootedJarLib(universe: universe, rooted: rooted)
    var workingClasses = universe.all
    let loadClass: ClassLoadHook?
    if let catalog = universe.lazyCatalog {
        loadClass = { name in try catalog.load(binary: name) }
    } else {
        loadClass = nil
    }
    for root in parsedRoots {
        if workingClasses[root.className] == nil {
            _ = try loadClass?(root.className)
            if let loaded = try universe.lazyCatalog?.load(binary: root.className) {
                workingClasses[root.className] = loaded
            }
        }
        guard let classFile = workingClasses[root.className],
            classFile.methods.contains(where: {
                $0.name == root.name && $0.descriptor == root.descriptor && $0.code != nil
            })
        else {
            throw BuildError.io("spacebound: root not found: \(canonicalRoot(root))")
        }
    }

    // Classes codegen sees. Unrooted libraries keep every input method.
    // Rooted libraries keep reached methods, superclass shells (layout),
    // and metadata shells for other loaded classes the closure references
    // (array components, casts, class tokens) even when none of their
    // methods are compiled. Vtables still name only methods that were
    // analyzed, so a shell does not export symbols the archive lacks.
    let emitClasses: [String: ClassFile]
    let analyses: [MethodRef: MethodAnalysis]
    let clinits: Set<String>
    let codegenHierarchy: ClassHierarchy
    let slots: [(name: String, descriptor: String)]
    let deadInvokes: Set<DeadInvoke>
    if rooted {
        func skipIntrinsicBody(_ ref: MethodRef, _ method: MethodInfo) -> Bool {
            isIntrinsic(
                owner: ref.className, name: ref.name, descriptor: ref.descriptor,
                isStatic: method.accessFlags & 0x0008 != 0)
                || isReplacedStreamBody(
                    className: ref.className, name: ref.name, descriptor: ref.descriptor)
        }
        let reachability = computeProgramReachability(
            entries: parsedRoots, classes: &workingClasses, includeObjectToString: false,
            skipBody: skipIntrinsicBody, loadClass: loadClass, externalOwnerSites: false)
        syncUniverseAfterReachability(universe: &universe, classes: workingClasses)
        deadInvokes = reachability.deadInvokes
        var analyzed: [MethodRef: MethodAnalysis] = [:]
        var diagnostics: [UnsupportedDiagnostic] = []
        for ref in reachability.methods.sorted(by: methodRefLess) {
            if universe.libNames.contains(ref.className) {
                continue
            }
            guard let classFile = universe.app[ref.className],
                let method = classFile.methods.first(where: {
                    $0.name == ref.name && $0.descriptor == ref.descriptor
                })
            else {
                diagnostics.append(UnsupportedDiagnostic(
                    context: MethodContext(
                        className: ref.className, methodName: ref.name, descriptor: ref.descriptor),
                    offset: nil, message: "no implementation to compile"))
                continue
            }
            if isIntrinsic(
                owner: ref.className, name: ref.name, descriptor: ref.descriptor,
                isStatic: method.accessFlags & 0x0008 != 0)
            {
                continue
            }
            guard method.code != nil else {
                diagnostics.append(UnsupportedDiagnostic(
                    context: MethodContext(
                        className: ref.className, methodName: ref.name, descriptor: ref.descriptor),
                    offset: nil, message: "no implementation to compile"))
                continue
            }
            do {
                analyzed[ref] = try analyzeMethod(classFile, method, hierarchy: universe.hierarchy)
            } catch let error as UnsupportedDiagnostic {
                diagnostics.append(error)
            }
        }
        if !diagnostics.isEmpty {
            throw BuildError.diagnostics(diagnostics.sorted { $0.description < $1.description })
        }
        var keep = Set(analyzed.keys.map(\.className))
        // A referenced class such as the component of `anewarray` is loaded
        // but may have no reached method. Codegen still needs its metadata.
        for name in reachability.classes.union(reachability.externalClasses)
            where universe.app[name] != nil
        {
            keep.insert(name)
        }
        for ref in analyzed.keys {
            guard let classFile = universe.app[ref.className],
                let method = classFile.methods.first(where: { $0.name == ref.name && $0.descriptor == ref.descriptor }),
                let code = method.code
            else { continue }
            for insn in code.instructions {
                guard insn.opcode == .ldc || insn.opcode == .ldcW,
                    case .constantPool(let index) = insn.operand,
                    let entry = try? classFile.pool.entry(at: index, source: ref.className),
                    case .class(let nameIndex) = entry,
                    let name = try? classFile.pool.utf8(at: nameIndex, source: ref.className),
                    universe.app[name] != nil
                else { continue }
                keep.insert(name)
            }
        }
        var pendingSupers = Array(keep)
        while let name = pendingSupers.popLast() {
            if let superName = universe.app[name]?.superClass, universe.app[superName] != nil,
                keep.insert(superName).inserted
            {
                pendingSupers.append(superName)
            }
        }
        var filtered: [String: ClassFile] = [:]
        for name in keep {
            let classFile = universe.app[name]!
            let methods = classFile.methods.filter { method in
                // Abstract and native methods have no body to compile, but
                // dispatch and metadata still need the declaration. Concrete
                // methods stay only when this archive compiled them.
                if method.code == nil || method.accessFlags & 0x0400 != 0 || method.accessFlags & 0x0100 != 0 {
                    return true
                }
                return analyzed[MethodRef(className: name, name: method.name, descriptor: method.descriptor)] != nil
            }
            filtered[name] = classFile.withMethods(methods)
        }
        var layoutClasses: [String: ClassFile] = [:]
        for (name, classFile) in universe.all where universe.libNames.contains(name) {
            layoutClasses[name] = classFile
        }
        for (name, classFile) in filtered {
            layoutClasses[name] = classFile
        }
        if rooted {
            for (name, classFile) in universe.app where classFile.accessFlags & 0x0200 != 0 {
                keep.insert(name)
            }
            // Re-filter emitClasses after widening `keep`.
            filtered = [:]
            for name in keep {
                let classFile = universe.app[name]!
                let methods = classFile.methods.filter { method in
                    if method.code == nil || method.accessFlags & 0x0400 != 0 || method.accessFlags & 0x0100 != 0 {
                        return true
                    }
                    return analyzed[MethodRef(className: name, name: method.name, descriptor: method.descriptor)] != nil
                }
                filtered[name] = classFile.withMethods(methods)
            }
            for (name, classFile) in filtered {
                layoutClasses[name] = classFile
            }
        }
        emitClasses = filtered
        analyses = analyzed
        var rootedClinits = Set<String>()
        for ref in analyzed.keys where ref.name == "<clinit>" && ref.descriptor == "()V" {
            rootedClinits.insert(ref.className)
        }
        let libClinits = universe.libNames.filter { name in
            universe.all[name]?.methods.contains { $0.name == "<clinit>" && $0.descriptor == "()V" } ?? false
        }
        clinits = rootedClinits.union(libClinits)
        codegenHierarchy = ClassHierarchy(classes: layoutClasses)
        slots = vtableSlots(classes: layoutClasses, reserved: universe.reserved)
    } else {
        var analyzed: [MethodRef: MethodAnalysis] = [:]
        var diagnostics: [UnsupportedDiagnostic] = []
        for className in universe.app.keys.sorted() {
            for method in universe.app[className]!.methods where method.code != nil {
                let ref = MethodRef(
                    className: className, name: method.name, descriptor: method.descriptor)
                do {
                    analyzed[ref] = try analyzeMethod(
                        universe.app[className]!, method, hierarchy: universe.hierarchy)
                } catch let error as UnsupportedDiagnostic {
                    diagnostics.append(error)
                }
            }
        }
        if analyzed.isEmpty && diagnostics.isEmpty {
            throw BuildError.io("no compilable methods in \(request.inputs.joined(separator: ", "))")
        }
        if !diagnostics.isEmpty {
            throw BuildError.diagnostics(diagnostics.sorted { $0.description < $1.description })
        }
        emitClasses = universe.app
        analyses = analyzed
        let appClinits = Set(universe.app.values.filter { classFile in
            classFile.methods.contains { $0.name == "<clinit>" && $0.descriptor == "()V" }
        }.map(\.thisClass))
        let libClinits = universe.libNames.filter { name in
            universe.all[name]?.methods.contains { $0.name == "<clinit>" && $0.descriptor == "()V" } ?? false
        }
        clinits = appClinits.union(libClinits)
        codegenHierarchy = universe.hierarchy
        slots = vtableSlots(classes: universe.all, reserved: universe.reserved)
        deadInvokes = []
    }

    try checkLibrarySlotLayout(universe.librarySlotTables, slots: slots)

    // Same admitted-JDK carve-outs as `spacebound build`: asserts in admitted
    // classes compile as disabled (field access initializes the owner, so the
    // `<clinit>` joins the closure exactly when needed), and class-level
    // fail-fast sweeps skip admitted classes while method-level diagnostics
    // still guard reached members.
    var assertionsAsDisabled = Set<String>()
    var admittedClasses = Set<String>()
    if !request.admits.isEmpty {
        let admitted = Set(request.admits.map(binaryClassName).filter { !$0.isEmpty })
        for name in admitted.sorted() where universe.app[name] != nil {
            admittedClasses.insert(name)
            guard let classFile = universe.app[name],
                classFile.fields.contains(where: { $0.name == "$assertionsDisabled" }),
                classFile.methods.contains(where: {
                    $0.name == "<clinit>" && $0.descriptor == "()V" && $0.code != nil
                })
            else { continue }
            assertionsAsDisabled.insert(name)
        }
    }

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

    let codegenContext = CodegenContext(
        hierarchy: codegenHierarchy, clinits: clinits,
        targetTriple: report.targetTriple, vtableSlots: slots,
        libs: universe.libNames, deadInvokes: deadInvokes,
        enumClasses: enumClassNames(classes: universe.all),
        assertionsAsDisabled: assertionsAsDisabled,
        admittedClasses: admittedClasses)

    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("spacebound-lib-\(UUID().uuidString)")
    do {
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    } catch {
        throw BuildError.io("cannot create temp dir: \(error)")
    }
    var removeTempOnSuccess = true
    defer {
        if removeTempOnSuccess {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }
    func failKeepingTemp(_ error: Error) throws -> Never {
        removeTempOnSuccess = false
        fputs("spacebound: keeping temp files at \(tempDir.path)\n", stderr)
        throw error
    }

    // One module per class, generated leniently so every blocker is
    // reported together; objects compile in parallel like a build.
    struct PendingLibModule: Sendable {
        var className: String
        var methodCount: Int
        var llURL: URL
        var oURL: URL
    }
    var pending: [PendingLibModule] = []
    var codegenDiagnostics: [UnsupportedDiagnostic] = []
    var moduleDigest = SHA256.Digest()
    var firstModuleInDigest = true
    for className in emitClasses.keys.sorted() {
        guard let classFile = emitClasses[className] else { continue }
        var methods: [(method: MethodInfo, analysis: MethodAnalysis)] = []
        for method in classFile.methods where method.code != nil {
            let ref = MethodRef(
                className: className, name: method.name, descriptor: method.descriptor)
            guard let analysis = analyses[ref] else { continue }
            methods.append((method, analysis))
        }
        let module: String
        if methods.isEmpty {
            do {
                module = try generateMetadataModule(classFile, context: codegenContext)
            } catch let error as UnsupportedDiagnostic {
                codegenDiagnostics.append(error)
                continue
            } catch {
                throw try failKeepingTemp(error)
            }
        } else {
            let (text, moduleDiagnostics) = generateModuleLenient(
                classFile, methods: methods, context: codegenContext)
            codegenDiagnostics += moduleDiagnostics
            if !moduleDiagnostics.isEmpty { continue }
            module = text
        }
        if !firstModuleInDigest {
            moduleDigest.update("\n")
        }
        firstModuleInDigest = false
        moduleDigest.update(module)
        let base = className.replacingOccurrences(of: "/", with: "_")
        let llURL = tempDir.appendingPathComponent("\(base).ll")
        let oURL = tempDir.appendingPathComponent("\(base).o")
        do {
            try module.write(to: llURL, atomically: true, encoding: .utf8)
        } catch {
            throw try failKeepingTemp(BuildError.io("cannot write \(llURL.path): \(error)"))
        }
        pending.append(PendingLibModule(
            className: className, methodCount: methods.count, llURL: llURL, oURL: oURL))
    }
    let modulesSha256 = moduleDigest.finalize()
    if !codegenDiagnostics.isEmpty {
        throw BuildError.diagnostics(
            codegenDiagnostics.sorted { $0.description < $1.description })
    }
    let compiler = ObjectCompiler(
        clang: clang.path, targetTriple: report.targetTriple, optimization: request.optimization,
        keyPrefix: [
            Toolchain.version, String(Toolchain.runtimeABIVersion),
            report.clangVersion, report.targetTriple,
        ],
        cache: objectCache)
    struct CompiledLibModule: Sendable {
        var className: String
        var methodCount: Int
        var oPath: String
    }
    let compiled: [CompiledLibModule]
    do {
        compiled = try parallelMap(items: pending, width: jobs) { item in
            let moduleText = try String(contentsOf: item.llURL, encoding: .utf8)
            _ = try compiler.compile(
                language: .ir, key: ["module", moduleText],
                args: [
                    "-c", "-x", "ir", item.llURL.path, "-o", item.oURL.path,
                    "--target=\(report.targetTriple)",
                ],
                output: item.oURL)
            return CompiledLibModule(
                className: item.className, methodCount: item.methodCount, oPath: item.oURL.path)
        }
    } catch {
        throw try failKeepingTemp(error)
    }
    var objectFiles: [String] = []
    for item in compiled {
        if request.verbose {
            print("spacebound: compile \(dotted(item.className)) (\(item.methodCount) methods)")
        }
        objectFiles.append(item.oPath)
    }

    let base: String
    if let name = request.name {
        base = name
    } else if let first = request.inputs.first {
        base = URL(fileURLWithPath: first).deletingPathExtension().lastPathComponent
    } else {
        throw try failKeepingTemp(BuildError.io("spacebound: need --name when the library has no class inputs"))
    }
    let archiveURL = URL(fileURLWithPath: base + ".a")
    let metaURL = URL(fileURLWithPath: base + ".sbmeta")
    if FileManager.default.fileExists(atPath: archiveURL.path) {
        // `ar rcs` merges: drop a stale archive so removed classes vanish.
        try? FileManager.default.removeItem(at: archiveURL)
    }
    let archiveSha256: String
    do {
        try runAr(archive: archiveURL.path, objects: objectFiles)
        archiveSha256 = SHA256.hex([UInt8](try Data(contentsOf: archiveURL)))
    } catch {
        throw try failKeepingTemp(error)
    }

    let packagedProvenance = (admission?.provenance ?? [:])
        .filter { emitClasses[$0.key] != nil }
        .map(\.value)
        .sorted { $0.name < $1.name }
    let openjdk = admission.map {
        openJDKIdentity(release: $0.release, classes: packagedProvenance)
    }
    let jdkCompiled = emitClasses.keys.filter { name in
        (name.hasPrefix("java/") || name.hasPrefix("jdk/"))
            && (emitClasses[name]?.methods.contains { $0.code != nil } ?? false)
    }.sorted()
    let meta = LibMeta(
        format: 1, archive: archiveURL.lastPathComponent,
        classes: emitClasses.keys.sorted().map { name in
            let classFile = emitClasses[name]!
            return LibClassMeta(
                name: name, superClass: classFile.superClass, interfaces: classFile.interfaces,
                accessFlags: classFile.accessFlags,
                fields: classFile.fields.map {
                    LibMember(name: $0.name, descriptor: $0.descriptor, accessFlags: $0.accessFlags)
                },
                methods: classFile.methods.map {
                    LibMember(name: $0.name, descriptor: $0.descriptor, accessFlags: $0.accessFlags)
                })
        },
        vtableSlots: slots.map { LibSlot(name: $0.name, descriptor: $0.descriptor) },
        target: report.targetTriple, runtimeABI: Toolchain.runtimeABIVersion,
        openjdk: packagedProvenance.isEmpty ? nil : openjdk,
        roots: rooted ? parsedRoots.map(canonicalRoot) : nil,
        archiveSha256: archiveSha256)
    do {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(meta).write(to: metaURL, options: .atomic)
    } catch {
        throw try failKeepingTemp(BuildError.io("cannot write \(metaURL.path): \(error)"))
    }
    if request.verbose {
        print("spacebound: wrote \(archiveURL.path) + \(metaURL.path) (\(emitClasses.count) classes)")
    }
    if let statsPath = request.statsJson {
        let stats: [String: Any] = [
            "classes": emitClasses.count,
            "methods": analyses.count,
            "jdk_classes_compiled": jdkCompiled,
            "modules_sha256": modulesSha256,
            "roots": parsedRoots.map(canonicalRoot),
            "target": report.targetTriple,
            "opt_level": request.optimization.rawValue,
            "runtime_abi_version": Toolchain.runtimeABIVersion,
            "seconds": ["total": Date().timeIntervalSince(started)],
        ]
        do {
            let data = try JSONSerialization.data(withJSONObject: stats, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: URL(fileURLWithPath: statsPath), options: .atomic)
        } catch {
            throw try failKeepingTemp(BuildError.io("cannot write stats JSON: \(error)"))
        }
    }
}

private func runAr(archive: String, objects: [String]) throws {
    let command = ["ar", "rcs", archive] + objects
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = command
    // Member mtimes would make the archive, and so its recorded digest,
    // differ between identical builds.
    var environment = ProcessInfo.processInfo.environment
    environment["ZERO_AR_DATE"] = "1"
    process.environment = environment
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    do {
        try process.run()
    } catch {
        throw BuildError.arFailed(command: command.joined(separator: " "), output: "\(error)")
    }
    process.waitUntilExit()
    if process.terminationStatus != 0 {
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        throw BuildError.arFailed(
            command: command.joined(separator: " "),
            output: String(data: data, encoding: .utf8) ?? "")
    }
}
