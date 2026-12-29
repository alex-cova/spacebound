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
    /// Dependency packs to compile against (resolved from the cache).
    public var packs: [String]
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
    /// Classes that must keep their metadata even when no root reaches a
    /// method of theirs (dependency packs pass the probe closure's shells).
    public var includeClasses: [String]
    public var reflection: ReflectionMode
    public var reflectionStrict: Bool
    public var missingClasses: MissingClassesMode
    /// Run Spring on the JVM to make its subclasses of input classes.
    public var springClasses: Bool
    /// Admit the built-in OpenJDK default slice in addition to `admits`.
    public var defaultJDKAdmits: Bool
    /// Directory for the written `.a`/`.sbmeta` (default: current directory).
    public var outputDirectory: String?
    /// Compile exactly the listed roots instead of recomputing their closure.
    /// Dependency packs derive exact roots from a project probe.
    public var exactRoots: Bool
    /// Dead invokes proved by a pack probe; preserved in exact compilation.
    public var deadInvokes: Set<DeadInvoke>
    /// Runtime capabilities the library depends on (from a pack probe or its
    /// own reachability closure).
    public var features: LibRuntimeFeatures?
    /// Target triple for the archive (default: the host Clang target).
    public var targetTriple: String?

    public init(
        name: String? = nil, libs: [String] = [], packs: [String] = [],
        cacheDir: String? = nil, jobs: Int? = nil, clang: String? = nil,
        verbose: Bool = false, statsJson: String? = nil, jdkHome: String? = nil,
        admits: [String] = [], roots: [String] = [],
        runtimeDir: String, inputs: [String], optimization: OptimizationLevel = .none,
        includeClasses: [String] = [], reflection: ReflectionMode = .minimal,
        reflectionStrict: Bool = false, missingClasses: MissingClassesMode = .error,
        springClasses: Bool = false, defaultJDKAdmits: Bool = false,
        outputDirectory: String? = nil, exactRoots: Bool = false,
        deadInvokes: Set<DeadInvoke> = [], features: LibRuntimeFeatures? = nil,
        targetTriple: String? = nil
    ) {
        self.name = name
        self.libs = libs
        self.packs = packs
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
        self.includeClasses = includeClasses
        self.reflection = reflection
        self.reflectionStrict = reflectionStrict
        self.missingClasses = missingClasses
        self.springClasses = springClasses
        self.defaultJDKAdmits = defaultJDKAdmits
        self.outputDirectory = outputDirectory
        self.exactRoots = exactRoots
        self.deadInvokes = deadInvokes
        self.features = features
        self.targetTriple = targetTriple
    }
}

/// Precompile inputs to a static archive plus `.sbmeta` metadata.
/// Fails with aggregated diagnostics when any method cannot compile.
public func runLib(_ request: LibRequest) throws {
    var request = request
    request.jobs = try effectiveJobs(request.jobs)
    let started = Date()
    if request.inputs.isEmpty && request.admits.isEmpty && !request.defaultJDKAdmits {
        throw BuildError.noInputs
    }
    if (!request.admits.isEmpty || request.defaultJDKAdmits) && request.roots.isEmpty
        && request.reflection != .full
    {
        throw BuildError.io("spacebound: --root is required when --admit is set")
    }
    if request.reflectionStrict && request.reflection != .inferred {
        throw BuildError.io("spacebound: --reflection-strict requires --reflection=inferred")
    }
    let jobs = max(1, request.jobs ?? ProcessInfo.processInfo.activeProcessorCount)
    let jobsEffective = jobs

    var libs = request.libs
    if !request.packs.isEmpty {
        let cache = request.cacheDir ?? defaultCacheDirectory()
        var seen = Set(libs.map { contentDigest(of: $0) ?? $0 })
        for reference in request.packs {
            let resolved = try resolvePackReference(reference, cacheDir: cache)
            for lib in resolved.libraries {
                let identity = contentDigest(of: lib) ?? lib
                guard seen.insert(identity).inserted else { continue }
                libs.append(lib)
            }
        }
    }
    var effectiveInputs = request.inputs
    var generatedInput: String?
    var springTemp: URL?
    if request.springClasses {
        let helper = BuildRequest(
            output: "", cacheDir: request.cacheDir, jobs: request.jobs, clang: request.clang,
            verbose: request.verbose, runtimeDir: request.runtimeDir, inputs: request.inputs,
            jdkHome: request.jdkHome, admits: request.admits,
            defaultJDKAdmits: request.defaultJDKAdmits, reflection: request.reflection,
            reflectionStrict: request.reflectionStrict, optimization: request.optimization,
            missingClasses: request.missingClasses, springClasses: true)
        if let directory = try makeSpringClasses(helper) {
            springTemp = directory
            let path = directory.appendingPathComponent("classes").path
            generatedInput = path
            effectiveInputs.append(path)
        }
    }
    defer { if let springTemp { try? FileManager.default.removeItem(at: springTemp) } }

    let clang = try Clang.resolve(explicitPath: request.clang)
    var report = try probeBuildToolchain(explicitClangPath: request.clang, cacheDir: request.cacheDir)
    if let target = request.targetTriple { report.targetTriple = target }
    var universe = try prepareUniverse(
        inputs: effectiveInputs, libs: libs, verbose: request.verbose,
        target: report.targetTriple, generatedInput: generatedInput)
    var admitNames: [String]
    if request.defaultJDKAdmits {
        admitNames = mergedBuildJDKAdmits(extra: request.admits)
    } else {
        var seen = Set<String>()
        admitNames = request.admits.map(binaryClassName).filter {
            !$0.isEmpty && seen.insert($0).inserted
        }
    }
    admitNames.removeAll { universe.libNames.contains($0) }
    let admitHome: String?
    if admitNames.isEmpty {
        admitHome = nil
    } else if let explicit = request.jdkHome, !explicit.isEmpty {
        admitHome = explicit
    } else if request.defaultJDKAdmits {
        admitHome = resolveJDKHome(explicit: nil)
        if admitHome == nil {
            throw BuildError.io(
                "spacebound: need --jdk or JAVA_HOME (or java on PATH) to admit OpenJDK classes")
        }
    } else {
        admitHome = nil
    }
    let admission = try admitJDKClasses(
        javaHome: admitHome, names: admitNames, into: &universe,
        requireDefaultJDK: request.defaultJDKAdmits, runtimeDir: request.runtimeDir)
    let admittedNames: Set<String> = admission.map { Set($0.provenance.keys) } ?? []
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
            if let loaded = try loadClass?(root.className) {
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
    var includedClasses = Set<String>()
    for raw in request.includeClasses {
        let name = binaryClassName(raw)
        if workingClasses[name] == nil {
            if let loaded = try loadClass?(name) {
                workingClasses[name] = loaded
            }
        }
        guard workingClasses[name] != nil else {
            throw BuildError.io("spacebound: include class not found: \(raw)")
        }
        includedClasses.insert(name)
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
    var compactVtableNumbers: [String: Int]?
    var libFeatures = request.features ?? LibRuntimeFeatures()
    if rooted {
        func skipIntrinsicBody(_ ref: MethodRef, _ method: MethodInfo) -> Bool {
            if isRuntimeOwnedClass(ref.className) { return true }
            if isHookedJDKBody(owner: ref.className, name: ref.name, descriptor: ref.descriptor) {
                return true
            }
            return isIntrinsic(
                owner: ref.className, name: ref.name, descriptor: ref.descriptor,
                isStatic: method.accessFlags & 0x0008 != 0, isLoaded: true)
        }
        let catalog = universe.lazyCatalog
        let inputNames = Set(workingClasses.keys).union(catalog?.indexedBinaryNames() ?? [])
        let applicationNames = Set(inputNames.filter {
            !isPlatformClassName($0) && !universe.libNames.contains($0)
        })
        let metadataHints = request.reflection == .minimal
            ? [] : try reachabilityHints(effectiveInputs, catalog: catalog)
        let springHints = request.reflection == .minimal ? [] : springReachabilityHints(
            inputs: effectiveInputs, catalog: catalog,
            provided: { inputNames.contains($0) || isPlatformClassName($0) },
            classFile: { name in
                if let loaded = workingClasses[name] { return loaded }
                return (try? catalog?.load(binary: name)) ?? nil
            })
        let hints = metadataHints + springHints
        let providers = inputServiceProviders(effectiveInputs, catalog: catalog)
        func runReachability(_ entries: [MethodRef]) -> ReachabilityResult {
            computeProgramReachability(
                entries: entries, classes: &workingClasses, includeObjectToString: false,
                skipBody: skipIntrinsicBody, loadClass: loadClass, externalOwnerSites: false,
                keepsNamedConstructors: request.reflection == .app,
                namedTextClasses: request.reflection == .app ? applicationNames : nil,
                sameArchive: catalog.map { cat in { cat.sameArchive($0, $1) } },
                hints: hints,
                inferReflection: request.reflection == .inferred,
                inferenceClasses: applicationNames,
                findServiceProviders: { providers },
                findClasses: { prefix in inputNames.filter { $0.hasPrefix(prefix) } })
        }
        var reachableMethods: Set<MethodRef>
        var reachabilityClasses = Set<String>()
        if request.exactRoots {
            var exact = Set<MethodRef>()
            for root in parsedRoots {
                if universe.libNames.contains(root.className)
                    || isRuntimeOwnedClass(root.className)
                {
                    continue
                }
                if workingClasses[root.className] == nil {
                    if let loaded = try loadClass?(root.className) {
                        workingClasses[root.className] = loaded
                    }
                }
                guard let classFile = workingClasses[root.className],
                    let method = classFile.methods.first(where: {
                        $0.name == root.name && $0.descriptor == root.descriptor
                    }), method.code != nil
                else { continue }
                if isIntrinsic(
                    owner: root.className, name: root.name, descriptor: root.descriptor,
                    isStatic: method.accessFlags & 0x0008 != 0, isLoaded: true)
                {
                    continue
                }
                exact.insert(root)
                reachabilityClasses.insert(root.className)
            }
            syncUniverseAfterReachability(universe: &universe, classes: workingClasses)
            reachableMethods = exact
            deadInvokes = request.deadInvokes
        } else {
            var reachability = runReachability(parsedRoots)
            syncUniverseAfterReachability(universe: &universe, classes: workingClasses)
            if request.reflection == .full {
                var extras: [MethodRef] = []
                for name in universe.app.keys.sorted()
                where !admittedNames.contains(name) && !universe.libNames.contains(name)
                    && !isRuntimeOwnedClass(name)
                {
                    guard let classFile = universe.app[name] else { continue }
                    for method in classFile.methods where method.code != nil {
                        let ref = MethodRef(
                            className: name, name: method.name, descriptor: method.descriptor)
                        guard !reachability.methods.contains(ref),
                            !isIntrinsic(
                                owner: name, name: method.name, descriptor: method.descriptor,
                                isStatic: method.accessFlags & 0x0008 != 0)
                        else { continue }
                        extras.append(ref)
                    }
                }
                if !extras.isEmpty {
                    extras.sort(by: methodRefLess)
                    reachability = runReachability(parsedRoots + extras)
                    syncUniverseAfterReachability(universe: &universe, classes: workingClasses)
                }
            }
            reachableMethods = reachability.methods
            reachabilityClasses = reachability.classes.union(reachability.externalClasses)
            deadInvokes = reachability.deadInvokes
            libFeatures.merge(LibRuntimeFeatures(
                readsGenerics: reachability.readsGenerics,
                convertsCharsets: reachability.convertsCharsets,
                findsResources: reachability.findsResources,
                makesProxies: reachability.makesProxies))
        }
        try throwInputLoadFailures(universe.lazyCatalog)
        var analyzed: [MethodRef: MethodAnalysis] = [:]
        var diagnostics: [UnsupportedDiagnostic] = []
        for ref in reachableMethods.sorted(by: methodRefLess) {
            if universe.libNames.contains(ref.className) { continue }
            if isRuntimeOwnedClass(ref.className) { continue }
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
                isStatic: method.accessFlags & 0x0008 != 0, isLoaded: true)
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
                analyzed[ref] = try analyzeMethod(classFile, method, hierarchy: universe.hierarchy, keepingFrames: false)
            } catch let error as UnsupportedDiagnostic {
                diagnostics.append(error)
            }
        }
        if !diagnostics.isEmpty {
            throw BuildError.diagnostics(diagnostics.sorted { $0.description < $1.description })
        }
        var keep = Set(analyzed.keys.map(\.className))
        keep.formUnion(includedClasses.filter { universe.app[$0] != nil })
        // A referenced class such as the component of `anewarray` is loaded
        // but may have no reached method. Codegen still needs its metadata.
        for name in reachabilityClasses where universe.app[name] != nil {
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
            guard let file = universe.app[name] else { continue }
            var parents = file.interfaces
            if let superName = file.superClass { parents.append(superName) }
            for parent in parents where universe.app[parent] != nil && keep.insert(parent).inserted {
                pendingSupers.append(parent)
            }
        }
        var filtered: [String: ClassFile] = [:]
        for name in keep {
            let classFile = universe.app[name]!
            if request.exactRoots {
                // Exact pack compilation still needs full method declarations
                // for dispatch and caller resolution. Codegen traps bodies
                // that this archive did not compile instead of referencing
                // missing symbols; LibMeta lists them as uncompiled.
                filtered[name] = classFile
                continue
            }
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
                if request.exactRoots {
                    filtered[name] = classFile
                    continue
                }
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
        slots = vtableSlots(classes: layoutClasses, reserved: universe.reserved, libraries: universe.libNames)
        if request.exactRoots {
            var pinned = universe.libraryVtableNumbers
            if pinned.isEmpty && !universe.reserved.isEmpty {
                for (index, slot) in universe.reserved.enumerated() {
                    pinned["\(slot.name)\n\(slot.descriptor)"] = index
                }
            }
            compactVtableNumbers = sharedVtableNumbers(
                slots: slots, hierarchy: codegenHierarchy,
                reservedCount: universe.reserved.count, pinnedNumbers: pinned)
        }
    } else {
        var analyzed: [MethodRef: MethodAnalysis] = [:]
        var diagnostics: [UnsupportedDiagnostic] = []
        for className in universe.app.keys.sorted() {
            for method in universe.app[className]!.methods where method.code != nil {
                let ref = MethodRef(
                    className: className, name: method.name, descriptor: method.descriptor)
                do {
                    analyzed[ref] = try analyzeMethod(
                        universe.app[className]!, method, hierarchy: universe.hierarchy, keepingFrames: false)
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
        slots = vtableSlots(classes: universe.all, reserved: universe.reserved, libraries: universe.libNames)
        deadInvokes = []
    }

    try checkLibrarySlotLayout(universe.librarySlotTables, slots: slots)

    // Same admitted-JDK carve-outs as `spacebound build`: asserts in admitted
    // classes compile as disabled (field access initializes the owner, so the
    // `<clinit>` joins the closure exactly when needed), and class-level
    // fail-fast sweeps skip admitted classes while method-level diagnostics
    // still guard reached members.
    var assertionsAsDisabled = Set<String>()
    let admittedClasses = admittedNames
    for name in admittedNames.sorted() where universe.app[name] != nil {
        guard let classFile = universe.app[name],
            classFile.fields.contains(where: { $0.name == "$assertionsDisabled" }),
            classFile.methods.contains(where: {
                $0.name == "<clinit>" && $0.descriptor == "()V" && $0.code != nil
            })
        else { continue }
        assertionsAsDisabled.insert(name)
    }
    assertionsAsDisabled.formUnion(universe.app.keys.filter {
        request.defaultJDKAdmits || $0.hasPrefix("org/aspectj/")
    })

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

    let missingClasses: MissingClasses
    if request.missingClasses == .runtime {
        let catalog = universe.lazyCatalog
        let loadedNames = Set(universe.all.keys)
        missingClasses = MissingClasses(
            hierarchy: universe.hierarchy,
            provided: { name in
                catalog?.contains(binary: name) == true || loadedNames.contains(name)
            },
            platformMissing: { name in isOptionalPlatformClass(name) },
            permitsMissingMethods: true)
    } else {
        missingClasses = .none
    }
    var jdkDataForLib: [String: [UInt8]] = [:]
    if let home = admitHome ?? resolveJDKHome(explicit: request.jdkHome) {
        let catalog = OnDemandJDKCatalog(
            javaHome: home, runtimeDirectory: request.runtimeDir)
        do {
            jdkDataForLib = try catalog.dataFiles(for: universe.all)
        } catch {
            throw BuildError.io("cannot read JDK data files: \(error)")
        }
    }
    jdkDataForLib = jdkDataForLib.merging(
        try packageVersions(of: universe.all, catalog: universe.lazyCatalog),
        uniquingKeysWith: { first, _ in first })
    let exactRoots = request.exactRoots
    let exactReflected: @Sendable (String) -> Bool = { _ in exactRoots }
    let codegenContext = CodegenContext(
        hierarchy: codegenHierarchy, clinits: clinits,
        targetTriple: report.targetTriple, vtableSlots: slots,
        sharedVtableNumbers: compactVtableNumbers,
        libs: universe.libNames,
        uncompiledLibraryMethods: universe.libUncompiled,
        deadInvokes: deadInvokes,
        enumClasses: enumClassNames(classes: universe.all),
        compiledMethods: request.exactRoots ? Set(analyses.keys) : nil,
        assertionsAsDisabled: assertionsAsDisabled,
        admittedClasses: admittedClasses,
        isReflected: exactReflected,
        makesProxies: libFeatures.makesProxies,
        missingClasses: missingClasses,
        jdkData: jdkDataForLib,
        hidesInternalSymbols: true)

    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("spacebound-lib-\(UUID().uuidString)")
    do {
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    } catch {
        throw BuildError.io("cannot create temp dir: \(error)")
    }
    defer { try? FileManager.default.removeItem(at: tempDir) }
    func failKeepingTemp(_ error: Error) throws -> Never {
        throw error
    }

    // One module per class, generated leniently so every blocker is
    // reported together; modules and objects compile in parallel like a
    // build. Large dependency packs would otherwise spawn one Clang per class.
    BuildCancellation.shared.install()
    try BuildCancellation.shared.check()
    let compiler = ObjectCompiler(
        clang: clang.path, targetTriple: report.targetTriple, optimization: request.optimization,
        keyPrefix: objectKeyPrefix(report), cache: objectCache)
    struct LibModuleResult: Sendable {
        var className: String
        var methodCount: Int
        var llURL: URL?
        var oURL: URL?
        var digest: String = ""
        var cached = false
        var diagnostics: [UnsupportedDiagnostic]
    }
    let classNames = emitClasses.keys.sorted()
    let pipelineOverride = ProcessInfo.processInfo.environment["SPACEBOUND_CLANG_PIPELINE"]
    let useBackendPipeline = pipelineOverride.map { $0 != "0" && $0.lowercased() != "false" }
        ?? (classNames.count >= 1024)
    let pipelineCodegenJobs = useBackendPipeline && jobs > 1 ? max(1, jobs / 3) : jobs
    let pipelineClangJobs = useBackendPipeline && jobs > 1 ? max(1, jobs - pipelineCodegenJobs) : jobs
    let backend = BackendExecutor(
        compiler: compiler, width: pipelineClangJobs, expectedModules: classNames.count,
        pipeline: useBackendPipeline)
    backend.start()
    let moduleGenerationStarted = Date()
    let generatedModules: [LibModuleResult]
    do {
        generatedModules = try parallelMap(items: classNames, width: pipelineCodegenJobs) { className in
            try BuildCancellation.shared.check()
            guard let classFile = emitClasses[className] else {
                return LibModuleResult(
                    className: className, methodCount: 0, llURL: nil, oURL: nil, diagnostics: [])
            }
            var methods: [(method: MethodInfo, analysis: MethodAnalysis)] = []
            for method in classFile.methods where method.code != nil {
                let ref = MethodRef(
                    className: className, name: method.name, descriptor: method.descriptor)
                guard let analysis = analyses[ref] else { continue }
                methods.append((method, analysis))
            }
            let module: [UInt8]
            if methods.isEmpty {
                do {
                    module = try generateMetadataModule(classFile, context: codegenContext).module
                } catch let error as UnsupportedDiagnostic {
                    return LibModuleResult(
                        className: className, methodCount: 0, llURL: nil, oURL: nil,
                        diagnostics: [error])
                }
            } else {
                let (text, moduleDiagnostics, _, _, _, _) = generateModuleLenient(
                    classFile, methods: methods, context: codegenContext)
                if !moduleDiagnostics.isEmpty {
                    return LibModuleResult(
                        className: className, methodCount: methods.count, llURL: nil, oURL: nil,
                        diagnostics: moduleDiagnostics)
                }
                module = text
            }
            let base = temporaryName(for: className)
            let llURL = tempDir.appendingPathComponent("\(base).ll")
            var oURL = tempDir.appendingPathComponent("\(base).o")
            do {
                try Data(module).write(to: llURL)
            } catch {
                throw BuildError.io("cannot write \(llURL.path): \(error)")
            }
            let digest = compiler.moduleDigest(module)
            let cached = compiler.cachedObjectURL(digest: digest).map { url in
                oURL = url
                return true
            } ?? false
            if !cached {
                backend.submitIR(
                    ObjectCompiler.IRJob(digest: digest, input: llURL, output: oURL),
                    bytes: module.count)
            }
            return LibModuleResult(
                className: className, methodCount: methods.count, llURL: llURL, oURL: oURL,
                digest: digest, cached: cached, diagnostics: [])
        }
    } catch {
        backend.abort()
        try failKeepingTemp(error)
    }
    let moduleGenerationEnded = Date()
    let codegenDiagnostics = generatedModules.flatMap(\.diagnostics)
    if !codegenDiagnostics.isEmpty {
        backend.abort()
        throw BuildError.diagnostics(
            codegenDiagnostics.sorted { $0.description < $1.description })
    }
    let pending = generatedModules.compactMap { module -> (LibModuleResult, URL, URL)? in
        guard let ll = module.llURL, let o = module.oURL else { return nil }
        return (module, ll, o)
    }
    var moduleDigest = SHA256.Digest()
    var firstModuleInDigest = true
    for (_, llURL, _) in pending {
        let text: String
        do {
            text = try String(contentsOf: llURL, encoding: .utf8)
        } catch {
            backend.abort()
            try failKeepingTemp(BuildError.io("cannot read \(llURL.path): \(error)"))
        }
        if !firstModuleInDigest { moduleDigest.update("\n") }
        firstModuleInDigest = false
        moduleDigest.update(text)
    }
    let modulesSha256 = moduleDigest.finalize()

    var backendStats = BackendStats()
    do {
        backendStats = try backend.wait()
    } catch {
        backend.abort()
        try failKeepingTemp(error)
    }
    var pipelineOverlapSeconds = 0.0
    var backendSpanSeconds = 0.0
    if let first = backendStats.firstWorkStarted, let last = backendStats.lastWorkEnded {
        backendSpanSeconds = last.timeIntervalSince(first)
    }
    if let irStart = backendStats.firstIRStarted, let irEnd = backendStats.lastIREnded {
        let overlapStart = max(irStart, moduleGenerationStarted)
        let overlapEnd = min(irEnd, moduleGenerationEnded)
        pipelineOverlapSeconds = max(0, overlapEnd.timeIntervalSince(overlapStart))
    }
    var objectFiles: [String] = []
    for (module, _, oURL) in pending {
        if request.verbose {
            print("spacebound: compile \(dotted(module.className)) (\(module.methodCount) methods)")
        }
        objectFiles.append(oURL.path)
    }

    let base: String
    if let name = request.name {
        base = name
    } else if let first = request.inputs.first {
        base = URL(fileURLWithPath: first).deletingPathExtension().lastPathComponent
    } else {
        try failKeepingTemp(BuildError.io("spacebound: need --name when the library has no class inputs"))
    }
    let outputDirectory = request.outputDirectory ?? "."
    let outputURL = URL(fileURLWithPath: outputDirectory, isDirectory: true)
    do {
        try FileManager.default.createDirectory(
            at: outputURL, withIntermediateDirectories: true)
    } catch {
        try failKeepingTemp(BuildError.io("cannot create output directory \(outputDirectory): \(error)"))
    }
    let archiveURL = outputURL.appendingPathComponent(base + ".a")
    let metaURL = outputURL.appendingPathComponent(base + ".sbmeta")
    if FileManager.default.fileExists(atPath: archiveURL.path) {
        // `ar rcs` merges: drop a stale archive so removed classes vanish.
        try? FileManager.default.removeItem(at: archiveURL)
    }
    let archiveSha256: String
    do {
        try runAr(archive: archiveURL.path, objects: objectFiles)
        archiveSha256 = SHA256.hex([UInt8](try Data(contentsOf: archiveURL)))
    } catch {
        try failKeepingTemp(error)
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
            func member(_ m: MethodInfo) -> LibMember {
                LibMember(name: m.name, descriptor: m.descriptor, accessFlags: m.accessFlags)
            }
            var compiled: [LibMember]
            var uncompiled: [LibMember]?
            if request.exactRoots {
                compiled = []
                var rest: [LibMember] = []
                for method in classFile.methods {
                    let hasBody = method.code != nil
                        && method.accessFlags & 0x0400 == 0 && method.accessFlags & 0x0100 == 0
                    let analyzedHere = analyses[MethodRef(
                        className: name, name: method.name, descriptor: method.descriptor)] != nil
                    if hasBody && !analyzedHere {
                        rest.append(member(method))
                    } else {
                        compiled.append(member(method))
                    }
                }
                if !rest.isEmpty { uncompiled = rest }
            } else {
                compiled = classFile.methods.map(member)
            }
            return LibClassMeta(
                name: name, superClass: classFile.superClass, interfaces: classFile.interfaces,
                accessFlags: classFile.accessFlags,
                fields: classFile.fields.map {
                    LibMember(name: $0.name, descriptor: $0.descriptor, accessFlags: $0.accessFlags)
                },
                methods: compiled,
                uncompiledMethods: uncompiled)
        },
        vtableSlots: slots.map { LibSlot(name: $0.name, descriptor: $0.descriptor) },
        target: report.targetTriple, runtimeABI: Toolchain.runtimeABIVersion,
        openjdk: packagedProvenance.isEmpty ? nil : openjdk,
        roots: rooted ? parsedRoots.map(canonicalRoot) : nil,
        archiveSha256: archiveSha256,
        vtableNumbers: compactVtableNumbers.map { map in
            map.compactMap { key, index -> LibVtableNumber? in
                let parts = key.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                guard parts.count == 2 else { return nil }
                return LibVtableNumber(
                    name: String(parts[0]), descriptor: String(parts[1]), index: index)
            }.sorted {
                if $0.index != $1.index { return $0.index < $1.index }
                if $0.name != $1.name { return $0.name < $1.name }
                return $0.descriptor < $1.descriptor
            }
        },
        features: (request.exactRoots || request.features != nil
            || libFeatures != LibRuntimeFeatures()) ? libFeatures : nil)
    do {
        // Metadata is a cache artifact: compact deterministic JSON keeps the
        // large pack libraries smaller and faster to decode.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(meta).write(to: metaURL, options: .atomic)
    } catch {
        try failKeepingTemp(BuildError.io("cannot write \(metaURL.path): \(error)"))
    }
    if request.verbose, request.outputDirectory == nil {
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
            "jobs_effective": jobsEffective,
            "runtime_abi_version": Toolchain.runtimeABIVersion,
            "clang_pipeline_enabled": useBackendPipeline,
            "clang_ir_batches": backendStats.irBatches,
            "clang_ir_modules": backendStats.irModules,
            "clang_ir_batch_max_modules": backendStats.maxBatchModules,
            "clang_ir_batch_max_bytes": backendStats.maxBatchBytes,
            "clang_processes": backendStats.clangProcesses,
            "clang_compile_sum_seconds": backendStats.moduleCompileSeconds,
            "clang_line_table_sum_seconds": backendStats.moduleLineTableSeconds,
            "clang_cache_store_sum_seconds": backendStats.moduleStoreSeconds,
            "pipeline_overlap_seconds": pipelineOverlapSeconds,
            "backend_span_seconds": backendSpanSeconds,
            "seconds": [
                "total": Date().timeIntervalSince(started),
                "module_generation": moduleGenerationEnded.timeIntervalSince(moduleGenerationStarted),
                "clang": backendSpanSeconds,
                "pipeline_overlap": pipelineOverlapSeconds,
            ],
        ]
        do {
            let data = try JSONSerialization.data(withJSONObject: stats, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: URL(fileURLWithPath: statsPath), options: .atomic)
        } catch {
            try failKeepingTemp(BuildError.io("cannot write stats JSON: \(error)"))
        }
    }
}

func runAr(archive: String, objects: [String]) throws {
    // A large dependency pack can have many thousands of objects; keep each
    // ar invocation well below the platform argument-length limit.
    let chunkSize = 400
    var start = 0
    repeat {
        let end = min(objects.count, start + chunkSize)
        let chunk = Array(objects[start ..< end])
        let command = ["ar", "rcs", archive] + chunk
        try BuildCancellation.shared.check()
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
        BuildCancellation.shared.register(process)
        defer { BuildCancellation.shared.unregister(process) }
        // Drain the pipe before waiting so warnings larger than the pipe
        // buffer cannot deadlock the child.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if let signal = BuildCancellation.shared.interruptedSignal {
            throw BuildError.cancelled(signal)
        }
        if process.terminationStatus != 0 {
            throw BuildError.arFailed(
                command: command.joined(separator: " "),
                output: String(data: data, encoding: .utf8) ?? "")
        }
        start = end
    } while start < objects.count
}
