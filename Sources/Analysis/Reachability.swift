import Cache
import ClassFile
import Foundation


/// A call site the static analysis cannot resolve: `invokedynamic`
/// (lambdas, string concatenation, pattern switches) or a
/// dynamically-computed constant. Recorded for diagnostics and for
/// milestone 5 scoping, never a hard error.
public struct DynamicSite: Sendable, Hashable {
    public let className: String
    public let methodName: String
    public let descriptor: String
    public let offset: Int
}

/// Everything reachable from an entry point: methods to compile, classes
/// whose layout matters, classes needing `<clinit>`, and external names.
public struct ReachabilityResult: Sendable, Equatable {
    public var reflection: ReflectionRequirements = [:]
    /// Reflection sites in inferred mode whose targets could not be bounded.
    public var unresolvedReflection: Set<ReflectionUnresolvedSite> = []
    public var methods: Set<MethodRef> = []
    /// The method that the search was in when it first found each of them. For
    /// a virtual call, that has the call or makes the object.
    public var foundIn: [MethodRef: MethodRef] = [:]
    public var classes: Set<String> = []
    /// Loaded classes that are actively used (instantiated or touched
    /// statically) and therefore need their `<clinit>` run.
    public var initializedClasses: Set<String> = []
    /// Classes that the program can have objects of.
    public var classesWithObjects: Set<String> = []
    public var externalClasses: Set<String> = []
    public var dynamicSites: Set<DynamicSite> = []
    /// Invokes omitted from this closure. Codegen throws if one is taken.
    public var deadInvokes: Set<DeadInvoke> = []
    /// Whether the code looks for files next to its classes.
    public var findsResources = false
    /// Classes whose constructors and setters `keepsNamedConstructors` kept,
    /// and interfaces that the program names.
    public var namedClasses: Set<String> = []
    /// Members of classes of the JDK that the program finds by name. The
    /// runtime may have them instead of a body; see `callClasses`.
    public var namedMembers: [String: Set<String>] = [:]
    /// Their superclasses, whose setters it kept too.
    public var setterClasses: Set<String> = []
    /// Exceptions whose constructor a `ForkJoinTask` calls through reflection.
    public var copiedThrowables: Set<String> = []
    /// Interfaces of the JDK that the program names or writes a lambda for.
    public var namedPlatformInterfaces: Set<String> = []
    /// Classes that `ServiceLoader` can make an object of.
    public var serviceProviders: Set<String> = []
    /// Classes of the JDK that its own code finds by name. See `certificateExtensions`.
    public var classesOfJDK: Set<String> = []
    /// Whether the program can get a charset that the runtime does not know.
    public var convertsCharsets = false
    /// A lookup by name can reach a charset that `java.base` does not have.
    public var findsOtherCharsets = false
    /// Classes of the JDK with methods that expressions may call.
    public var classesOfExpressions: Set<String> = []
    /// Whether the code makes dynamic proxies.
    public var makesProxies = false
    /// See `proxiedPlatformInterfaces`. Only for `keepsNamedConstructors`.
    public var proxiedPlatformInterfaces: Set<String> = []
    /// Whether the code asks for generic signatures.
    public var readsGenerics = false
    /// Methods of classes that are not loaded (such as runtime-owned JDK
    /// classes) that `Class.getMethod` names and reflection may call.
    /// Methods of the JDK that calls through a table reach. Some have no code
    /// in the program, because the runtime has something else for them.
    public var platformTargets: Set<MethodRef> = []
    public var reflectedExternalMethods: [String: Set<String>] = [:]
}

/// A recorded virtual/interface call site needing override checks.
struct VirtualSite: Hashable {
    let receiverRoot: String
    let name: String
    let descriptor: String
    let isInterface: Bool
    /// The package of a package-private method, which others do not override.
    var package: Substring?
}

/// Compute the transitive closure from `entry`. Unknown classes resolve to
/// external names. `invokedynamic` sites are recorded. String concatenation
/// is not followed. `LambdaMetafactory.metafactory` enqueues its
/// implementation method.
/// Override edges are handled in both directions: a site registered before
/// or after a subclass becomes reachable still discovers the override.
/// The synthetic `Object.toString` site stays on (existing callers).
public func computeReachability(
    entry: MethodRef, classes: [String: ClassFile]
) -> ReachabilityResult {
    computeReachability(entries: [entry], classes: classes, includeObjectToString: true)
}

/// Transitive closure from several roots sharing one worklist.
/// `includeObjectToString` records the synthetic `Object.toString` site
/// codegen uses for `String.valueOf(Object)` and `println(Object)`. Rooted
/// library compilation turns it off unless that closure actually calls
/// those helpers, so an unused override such as `AbstractCollection.toString`
/// is not pulled in.
/// `skipBody` marks methods the runtime replaces. Their callees are not
/// the code that runs, so they stay out of the closure.
/// Load a class referenced from bytecode when jar indexing deferred ingest.
public typealias ClassLoadHook = @Sendable (String) throws -> ClassFile?

/// The interfaces of the classes that the runtime has instead of class files,
/// which `Class.getInterfaces` answers from a table.
private let runtimeClassInterfaces = [
    "java/lang/Appendable", "java/lang/AutoCloseable", "java/lang/Iterable", "java/lang/Runnable",
    "java/lang/constant/Constable", "java/lang/constant/ConstantDesc", "java/lang/invoke/TypeDescriptor$OfField",
    "java/lang/reflect/AnnotatedElement", "java/lang/reflect/GenericDeclaration", "java/lang/reflect/Member",
    "java/time/temporal/TemporalUnit", "java/util/Collection", "java/util/SequencedCollection",
    "java/util/stream/BaseStream",
]

/// The structural member shape of one class: what reachability's scan-time
/// decisions may depend on (hierarchy, members, modifiers and body presence),
/// without bytecode, attributes or constant-pool indices. A body edit keeps
/// this shape; adding/removing a member or changing the hierarchy does not.
public func reachabilityMemberShape(of file: ClassFile) -> String {
    var parts: [String] = [
        "class", file.thisClass, String(file.accessFlags),
        file.superClass ?? "", String(file.interfaces.count),
    ]
    parts += file.interfaces
    parts.append("fields:\(file.fields.count)")
    for field in file.fields {
        parts += [field.name, field.descriptor, String(field.accessFlags)]
    }
    parts.append("methods:\(file.methods.count)")
    for method in file.methods {
        parts += [
            method.name, method.descriptor, String(method.accessFlags),
            method.code == nil ? "no-code" : "code",
        ]
    }
    return cacheKey(parts: parts)
}

/// `deadInvokes` are calls a constant-format proof says cannot run. They
/// are not enqueued and do not record a virtual site.
/// `stopsAt` tells whether code of one class that uses another ends the program
/// there, so that nothing of the other class is needed.
/// `externalOwnerSites` records a virtual call whose owner is not loaded
/// (`Object.hashCode` without the JDK) so loaded overrides are compiled.
/// Rooted libraries turn it off: their closure is what the roots reach,
/// and a dispatch to an omitted override traps.
public func computeReachability(
    entries: [MethodRef], classes: [String: ClassFile], includeObjectToString: Bool = true,
    skipBody: ((MethodRef, MethodInfo) -> Bool)? = nil,
    deadInvokes: Set<DeadInvoke> = [],
    externalOwnerSites: Bool = true, requirements: ReflectionRequirements = [:],
    inferReflection: Bool = false, inferenceClasses: Set<String>? = nil
) -> ReachabilityResult {
    var copy = classes
    return computeReachability(
        entries: entries, classes: &copy, includeObjectToString: includeObjectToString,
        skipBody: skipBody, deadInvokes: deadInvokes, loadClass: nil,
        externalOwnerSites: externalOwnerSites, requirements: requirements,
        inferReflection: inferReflection, inferenceClasses: inferenceClasses)
}

/// One run of reachability with state that a later pass can continue from.
/// Continuing is valid only when the change adds roots, sites or edges: the
/// format-closure loop drops dead invokes one pass at a time, which only adds
/// edges. Removing anything needs a fresh session.
public final class ReachabilitySession {
    var entries: [MethodRef]
    var entryClasses: Set<String>
    let skipBody: ((MethodRef, MethodInfo) -> Bool)?
    let loadClass: ClassLoadHook?
    let loadShell: ClassLoadHook?
    let externalOwnerSites: Bool
    let keepsNamedConstructors: Bool
    let namedTextClasses: Set<String>?
    let sameArchive: ((String, String) -> Bool)?
    var expressions: ExpressionNames
    var hints: [ReachabilityHint]
    let inputRequirements: ReflectionRequirements
    let stopsAt: (_ caller: String, _ owner: String, _ member: (name: String, descriptor: String)?) -> Bool
    let hasRuntimeBody: (MethodRef) -> Bool
    let findServiceProviders: () -> [String: [String]]
    let findClasses: (_ prefix: String) -> [String]

    var result = ReachabilityResult()
    /// The loaded classes. A live scan records what it looks up here.
    var hierarchy: ClassHierarchy
    var makesPrintStreams = false
    var rules: FrameworkRules! = nil
    // Code generation finds an inherited method by its superclass, also in a
    // class that nothing makes objects of, which has no other use here.
    var withSuperclasses = Set<String>()
    func ensureLoadedWithSuperclasses(_ name: String) {
        record(.ensureLoadedWithSuperclasses(name)) {
        var next: String? = name
        while let each = next, withSuperclasses.insert(each).inserted {
            ensureLoaded(each)
            next = hierarchy.superclassName(of: each)
        }
        }
    }
    var queue: [MethodRef] = []
    var reflectionQueue: [ReflectionRequirement] = []
    var queuedReflection = Set<ReflectionRequirement>()
    var followedReflection = Set<ReflectionRequirement>()
    var pendingReflection: [String: [ReflectionRequirement]] = [:]
    var introspectedClasses = Set<String>()
    let inferReflection: Bool
    let inferenceClasses: Set<String>?
    var inferredMethods = Set<MethodRef>()
    let analyzedSpringBeans: Set<String>
    var hintsByCondition: [String: [ReachabilityHint]]
    var conditional: [ReachabilityHint] = []
    var objectsByRoot: [String: [String]] = [:]
    private var sitesByRoot: [String: [VirtualSite]] = [:]
    private var knownSites = Set<VirtualSite>()
    var classOrder: [String] = []
    var usesPackages = false
    var keepsEllipticCurves = false
    var keepsXMLSignatures = false
    /// The providers of other modules that the program asks for.
    private var keptModuleProviders = Set<String>()
    var keepsManagementProvider = false
    /// See `noteManagementBean`.
    var introspectsBeans = false
    var beanTypes = Set<String>()
    var keepsKeyStores = false
    var readsAnnotations = false
    var annotated: [String] = []
    var signed: [String] = []
    var knownBySignature = Set<String>()
    var isReadingSignatures = false
    var readsInterfaces = false
    var readsMemberClasses = false
    var readsPermittedClasses = false
    var loadsServices = false
    var serviceProviders: [String: [String]] = [:]
    var namedByText = Set<String>()
    var notedThreadIsVirtual = false
    var finalizerSupportAdded = false
    var serializationConstructorsKept = Set<String>()
    var enumTokens: Set<String> = []
    var reachesEnumLookup = false
    var makesStandardStreams = false
    var notedMemberTypes = Set<String>()
    var searchedMethods = Set<String>()
    /// Whether the program serializes objects, and the classes found before.
    var makesObjectStreams = false
    var serializableLater: [String] = []
    private var searchedMethodsByType: [String: Set<String>] = [:]
    private var ownersOfAnnotated = Set<String>()
    /// See `noteTextCall`. The keys are names and descriptors.
    private var textCalls: [String: [TextCall]] = [:]
    /// The methods that look for a method by a name that they get, and its slot.
    private var nameArguments: [String: [(MethodRef, Int)]] = [:]
    private var methodNameIndex: [String: [String: [Int]]] = [:]
    private var sortedObjectTypes: [String] = []
    private var sortedObjectTypesDirty = true
    private var pendingSearchedMethodNames = Set<String>()
    private var pendingSearchedObjectTypes = Set<String>()
    private var ancestorsCache: [String: [String]] = [:]
    var usesThreadPool = false
    var scansBeforePool: [MethodRef] = []
    var deadInvokes: Set<DeadInvoke>
    var includeObjectToString: Bool
    var started = false
    var scanned: MethodRef?
    /// Persistent per-method scan summaries, when the driver provides a cache.
    var summaryStore: ReachabilitySummaryStore?
    private var summaryRecording: [ScanAction]?
    private var summaryDepth = 0
    let summaryConfigKey: String
    /// The classes that the scan in progress has loaded.
    private var loadedByScan: Set<String> = []
    /// Whether there is a class file for a name that is not loaded yet.
    private var loadable: [String: Bool] = [:]
    /// Set while a live scan records what it reads.
    private var reads: FactRecorder?
    private var factAnswers: [String: KnownFact] = [:]
    /// The key of the calls that a proof drops from each method. A summary is
    /// the scan of a method without them, so it holds only for the same ones.
    private var summaryDeadByCaller: [MethodRef: String]
    var summaryVariantPool0: String
    var summaryVariantPool1: String
    var deadSkipped = Set<MethodRef>()
    var deadSkippedOrder: [MethodRef] = []
    private struct ResolveKey: Hashable {
        let className: String
        let name: String
        let descriptor: String
        let kind: InvokeKind
    }
    private var resolveCache: [ResolveKey: ResolvedMethod] = [:]
    private var superChainCache: [String: [String]] = [:]
    private var interfacesCache: [String: [String]] = [:]
    /// Callers that saw a class missing when they named one of its members.
    /// Once the class is loaded, those callers are scanned again live so the
    /// continued session matches one that had the class from the start.
    private var pendingExternalCallers: [String: Set<MethodRef>] = [:]
    private var pendingRescans: [MethodRef] = []
    private var pendingRescanSet = Set<MethodRef>()
    private var pendingNotes: [String] = []
    private var pendingNoteSet = Set<String>()
    private var pendingMemberTypeRetries: [String] = []
    private var pendingMemberTypeRetrySet = Set<String>()
    private var deferredMemberTypes = Set<String>()
    private var loadedMissingNamedTypes = Set<String>()
    private var missingNamedTypes = Set<String>()
    private var generatedMemberClasses: [String: String] = [:]
    private var retryThrowableCopies = false

    public init(
        entries: [MethodRef], classes: [String: ClassFile], includeObjectToString: Bool,
        skipBody: ((MethodRef, MethodInfo) -> Bool)?, deadInvokes: Set<DeadInvoke>,
        loadClass: ClassLoadHook?, loadShell: ClassLoadHook? = nil,
        externalOwnerSites: Bool, keepsNamedConstructors: Bool,
        namedTextClasses: Set<String>?, sameArchive: ((String, String) -> Bool)?,
        expressions: ExpressionNames, hints: [ReachabilityHint], requirements: ReflectionRequirements = [:],
        inferReflection: Bool = false, inferenceClasses: Set<String>? = nil,
        stopsAt: @escaping (_ caller: String, _ owner: String, _ member: (name: String, descriptor: String)?) -> Bool,
        hasRuntimeBody: @escaping (MethodRef) -> Bool,
        findServiceProviders: @escaping () -> [String: [String]],
        findClasses: @escaping (_ prefix: String) -> [String],
        summaryStore: ReachabilitySummaryStore? = nil
    ) {
        self.entries = entries
        self.entryClasses = Set(entries.map(\.className))
        self.skipBody = skipBody
        self.loadClass = loadClass
        self.loadShell = loadShell
        self.externalOwnerSites = externalOwnerSites
        self.keepsNamedConstructors = keepsNamedConstructors
        self.namedTextClasses = namedTextClasses
        self.sameArchive = sameArchive
        self.expressions = expressions
        self.hints = hints
        self.inputRequirements = requirements
        analyzedSpringBeans = Set(requirements.compactMap { requirement, origins in
            guard case .type(let name) = requirement.target,
                origins.contains(.springComponent)
            else { return nil }
            return name
        })
        result.reflection = requirements
        self.inferReflection = inferReflection
        self.inferenceClasses = inferenceClasses
        reflectionQueue = requirements.keys.sorted {
            ($0.target.identity, $0.capability.rawValue) > ($1.target.identity, $1.capability.rawValue)
        }
        queuedReflection = Set(requirements.keys)
        self.stopsAt = stopsAt
        self.hasRuntimeBody = hasRuntimeBody
        self.findServiceProviders = findServiceProviders
        self.findClasses = findClasses
        self.hierarchy = ClassHierarchy(classes: classes)
        self.hintsByCondition = Dictionary(
            grouping: hints.filter { $0.condition != nil }, by: { $0.condition! })
        self.deadInvokes = deadInvokes
        self.includeObjectToString = includeObjectToString
        self.summaryStore = summaryStore
        self.summaryConfigKey = reachabilitySummaryConfigKey(
            keepsNamedConstructors: keepsNamedConstructors, externalOwnerSites: externalOwnerSites,
            inferReflection: inferReflection, namedTextClasses: namedTextClasses,
            inferenceClasses: inferenceClasses)
        self.summaryDeadByCaller = reachabilityDeadVariants(deadInvokes)
        self.summaryVariantPool0 = summaryConfigKey + "|pool=0"
        self.summaryVariantPool1 = summaryConfigKey + "|pool=1"
        result.deadInvokes = deadInvokes
    }

    /// Continue this session for a later build pass that only appends roots,
    /// expression names or synthetic call classes. All changes are additive, so
    /// the existing reachable graph and work caches stay valid; only the new
    /// effects are queued for the next `run`. Returns false when anything was
    /// removed or changed in a way that needs a fresh session.
    @discardableResult
    public func extend(
        entries newEntries: [MethodRef], expressions newExpressions: ExpressionNames,
        classes newClasses: [String: ClassFile], includeObjectToString newInclude: Bool,
        hints newHints: [ReachabilityHint], requirements newRequirements: ReflectionRequirements,
        configKey newConfigKey: String
    ) -> Bool {
        guard started, queue.isEmpty, reflectionQueue.isEmpty, conditional.isEmpty,
            annotated.isEmpty, signed.isEmpty, !listsMembers,
            !(includeObjectToString && !newInclude),
            summaryConfigKey == newConfigKey,
            hints == newHints, inputRequirements == newRequirements,
            newExpressions.methods.isSuperset(of: expressions.methods),
            newExpressions.fields.isSuperset(of: expressions.fields),
            newExpressions.types.isSuperset(of: expressions.types),
            newEntries.count >= entries.count,
            Array(newEntries.prefix(entries.count)) == entries
        else { return false }
        var addedClasses: [ClassFile] = []
        for (name, newFile) in newClasses {
            guard let old = hierarchy.classes[name] else {
                // Only generated call classes may appear between passes. They
                // are not named by existing bytecode, so old scans stay valid.
                guard CallClass.contains(name) else { return false }
                addedClasses.append(newFile)
                continue
            }
            if old.sourceDigest != newFile.sourceDigest
                || old.accessFlags != newFile.accessFlags
                || old.methods.count != newFile.methods.count
                || old.fields.count != newFile.fields.count
            {
                guard CallClass.contains(name),
                    newFile.accessFlags == old.accessFlags,
                    newFile.fields.count == old.fields.count
                else { return false }
                func callMethodKey(_ method: MethodInfo) -> String {
                    "\(method.name)\t\(method.descriptor)"
                }
                var byKey: [String: MethodInfo] = [:]
                for method in newFile.methods { byKey[callMethodKey(method)] = method }
                for method in old.methods {
                    guard let updated = byKey[callMethodKey(method)],
                        updated.accessFlags == method.accessFlags,
                        updated.code?.code == method.code?.code
                    else { return false }
                }
                if !old.fields.isEmpty {
                    guard old.fields.map({ "\($0.name)\t\($0.descriptor)\t\($0.accessFlags)" })
                        == newFile.fields.map({ "\($0.name)\t\($0.descriptor)\t\($0.accessFlags)" })
                    else { return false }
                }
                addedClasses.append(newFile)
            }
        }
        for name in hierarchy.classes.all.keys where newClasses[name] == nil { return false }
        let addedMethods = newExpressions.methods.subtracting(expressions.methods)
        let addedTypes = newExpressions.types.subtracting(expressions.types)
        if !addedClasses.isEmpty {
            for file in addedClasses {
                hierarchy.add(file)
            }
            resolveCache.removeAll(keepingCapacity: true)
            superChainCache.removeAll(keepingCapacity: true)
            interfacesCache.removeAll(keepingCapacity: true)
            retryThrowableCopies = true
        }
        expressions = newExpressions
        let newRoots = Array(newEntries[entries.count...])
        entries = newEntries
        entryClasses.formUnion(newRoots.map(\.className))
        factAnswers = [:]
        loadable = [:]
        scanned = nil
        if !addedTypes.isEmpty {
            for type in addedTypes.sorted() { keepExpressionType(type) }
        }
        if !addedMethods.isEmpty {
            for name in classOrder { keepExpressionMethods(of: name, names: addedMethods) }
        }
        for root in newRoots {
            // A fresh session enqueues every entry before scanning, so no root
            // carries a "found in" parent.
            result.foundIn.removeValue(forKey: root)
            noteInitialized(root.className)
            enqueue(root)
        }
        return true
    }

    /// The classes currently loaded, including those loaded during the search.
    public var loadedClasses: [String: ClassFile] { hierarchy.classes.all }
    public var currentDeadInvokes: Set<DeadInvoke> { deadInvokes }

    @inline(__always)
    private func record<T>(_ action: @autoclosure () -> ScanAction, _ body: () -> T) -> T {
        guard summaryRecording != nil, summaryDepth == 0 else { return body() }
        summaryRecording!.append(action())
        summaryDepth += 1
        // Only where the scan cannot go on by what the action returns.
        let recorder = T.self == Void.self ? reads : nil
        if recorder != nil {
            reads = nil
            hierarchy.recorder = nil
        }
        defer {
            summaryDepth -= 1
            if let recorder {
                reads = recorder
                hierarchy.recorder = recorder
            }
        }
        return body()
    }

    /// The classes whose names start with `prefix`.
    private func classNames(startingWith prefix: String) -> [String] {
        reads?.note(.names(prefix))
        return findClasses(prefix)
    }

    private func isSameArchive(_ first: String, _ second: String) -> Bool? {
        reads?.note(.type(first))
        reads?.note(.type(second))
        return sameArchive?(first, second)
    }

    /// What of a fact does not change during a search, and the answers made of
    /// it. A search checks hundreds of thousands, most of them many times.
    private final class KnownFact {
        /// The class of a `.type` fact.
        let typeName: String?
        /// The answer, or the part of it that does not depend on what is loaded.
        let fixed: String
        var notFound: String?
        var notLoadedBefore: String?
        var loadedBefore: String?

        init(typeName: String?, fixed: String) {
            self.typeName = typeName
            self.fixed = fixed
        }
    }

    private func knownFact(_ encoded: String) -> KnownFact {
        if let known = factAnswers[encoded] { return known }
        let known: KnownFact
        switch Fact(encoded: encoded) {
        case .type(let name):
            let token = summaryStore?.classToken?(name)
                ?? hierarchy.classes.all[name].map(reachabilityMemberShape) ?? "-"
            known = KnownFact(
                typeName: name,
                fixed: "\(namedTextClasses?.contains(name) == true) "
                    + "\(inferenceClasses?.contains(name) == true) \(token)")
        case .names(let prefix):
            known = KnownFact(typeName: nil, fixed: cacheKey(parts: findClasses(prefix).sorted()))
        default:
            known = KnownFact(typeName: nil, fixed: "?")
        }
        factAnswers[encoded] = known
        return known
    }

    /// What an encoded `Fact` is in this program, where the search is now.
    private func answer(_ encoded: String) -> String {
        let known = knownFact(encoded)
        guard let name = known.typeName else { return known.fixed }
        // A scan goes by whether the class is there, and by whether loading it
        // finds one. Both can differ in another program with the same classes.
        let isLoaded = hierarchy.classes.all[name] != nil
        if isLoaded, !loadedByScan.contains(name) {
            if let answer = known.loadedBefore { return answer }
            let answer = "true true \(known.fixed)"
            known.loadedBefore = answer
            return answer
        }
        if isLoaded || canLoad(name) {
            if let answer = known.notLoadedBefore { return answer }
            let answer = "false true \(known.fixed)"
            known.notLoadedBefore = answer
            return answer
        }
        if let answer = known.notFound { return answer }
        let answer = "false false \(known.fixed)"
        known.notFound = answer
        return answer
    }

    private func canLoad(_ name: String) -> Bool {
        guard name != printStreamClass || makesPrintStreams else { return false }
        if let known = loadable[name] { return known }
        let found = (try? loadClass?(name)) ?? nil ?? (try? loadShell?(name)) ?? nil
        loadable[name] = found != nil
        return found != nil
    }

    /// Scan a method and record both what follows from it and what was read
    /// for that.
    private func scanRecording(
        ref: MethodRef, classFile: ClassFile, method: MethodInfo, code: CodeAttribute,
        store: ReachabilitySummaryStore, digest: String, variant: String
    ) {
        let recorder = FactRecorder()
        recorder.note(.type(ref.className))
        reads = recorder
        hierarchy.recorder = recorder
        loadedByScan = []
        // A memo would answer without the lookups that the summary has to have.
        rules?.forgetMemos()
        summaryRecording = []
        summaryDepth = 0
        scanLive(ref: ref, classFile: classFile, method: method, code: code)
        let actions = summaryRecording ?? []
        summaryRecording = nil
        summaryDepth = 0
        reads = nil
        hierarchy.recorder = nil
        let facts = recorder.facts.map(\.encoded).sorted().map { (fact: $0, answer: answer($0)) }
        loadedByScan = []
        store.record(ref, classDigest: digest, variant: variant, facts: facts, actions: actions)
    }

    private func summaryVariant(for ref: MethodRef) -> String {
        let variant = usesThreadPool ? summaryVariantPool1 : summaryVariantPool0
        guard let dead = summaryDeadByCaller[ref] else { return variant }
        return variant + "|" + dead
    }

    private func insertNamedClassValue(_ name: String) {
        _ = result.namedClasses.insert(name)
    }
    private func insertNamedPlatformInterfaceValue(_ name: String) {
        _ = result.namedPlatformInterfaces.insert(name)
    }
    private func insertSetterClassValue(_ name: String) {
        _ = result.setterClasses.insert(name)
    }
    private func recordReflectedExternalMethodValue(_ owner: String, _ method: String) {
        _ = result.reflectedExternalMethods[owner, default: []].insert(method)
    }
    private func recordExternalClassValue(_ name: String) {
        _ = result.externalClasses.insert(name)
        guard !hierarchy.isLoaded(name), let caller = scanned else { return }
        pendingExternalCallers[name, default: []].insert(caller)
    }

    private func queueRescan(_ ref: MethodRef) {
        if pendingRescanSet.insert(ref).inserted { pendingRescans.append(ref) }
    }

    private func queuePendingNote(_ name: String) {
        if pendingNoteSet.insert(name).inserted { pendingNotes.append(name) }
    }
    private func recordDynamicSiteValue(_ site: DynamicSite) {
        _ = result.dynamicSites.insert(site)
    }
    private func namedByTextValue(_ name: String) {
        _ = namedByText.insert(name)
        if result.classes.contains(name) { noteInitialized(name) }
    }
    private func poolScanValue(_ ref: MethodRef) {
        scansBeforePool.append(ref)
    }
    private func applyServiceHint(_ hint: ReachabilityHint) {
        guard let condition = hint.condition else { return }
        if result.classes.contains(condition) || condition == keyStoreUse && keepsKeyStores {
            conditional.append(hint)
        } else {
            hintsByCondition[condition, default: []].append(hint)
        }
    }
    private func applyStandardStreams() {
        guard !makesStandardStreams else { return }
        makesStandardStreams = true
        for method in standardStreamMethods { noteCall(method) }
    }
    func insertNamedClass(_ name: String) {
        record(.insertNamedClass(name)) { insertNamedClassValue(name) }
    }
    func insertNamedPlatformInterface(_ name: String) {
        record(.insertNamedPlatformInterface(name)) { insertNamedPlatformInterfaceValue(name) }
    }
    func insertSetterClass(_ name: String) {
        record(.insertSetterClass(name)) { insertSetterClassValue(name) }
    }
    func recordReflectedExternalMethod(_ owner: String, _ method: String) {
        record(.recordReflectedExternalMethod(owner, method)) {
            recordReflectedExternalMethodValue(owner, method)
        }
    }
    func recordExternalClass(_ name: String) {
        record(.recordExternalClass(name)) { recordExternalClassValue(name) }
    }
    func recordDynamicSite(_ site: DynamicSite) {
        record(.recordDynamicSite(site)) { recordDynamicSiteValue(site) }
    }
    func namedByText(_ name: String) {
        record(.namedByText(name)) { namedByTextValue(name) }
    }
    func poolScan(_ ref: MethodRef) {
        record(.poolScan(ref)) { poolScanValue(ref) }
    }
    func addServiceHint(_ hint: ReachabilityHint) {
        record(.serviceHint(hint)) { applyServiceHint(hint) }
    }

    /// A copy of the result with named types that only became loadable after
    /// they were first seen. The live session keeps its own state unchanged so
    /// later proxy/reflection expansions match a fresh pass.
    private func returnedResult() -> ReachabilityResult {
        guard !loadedMissingNamedTypes.isEmpty else { return result }
        var copy = result
        copy.namedClasses.formUnion(loadedMissingNamedTypes)
        return copy
    }

    /// Run the search, or continue from the previous run when `deadInvokes`
    /// only removed suppressions and `includeObjectToString` only turned on.
    /// Returns nil when the change would remove edges or sites; the caller
    /// must then use a fresh session.
    public func run(deadInvokes newDead: Set<DeadInvoke>, includeObjectToString newInclude: Bool) -> ReachabilityResult? {
        if !started {
            deadInvokes = newDead
            includeObjectToString = newInclude
            result.deadInvokes = newDead
            start()
            started = true
            drain()
            return returnedResult()
        }
        guard newDead.isSubset(of: deadInvokes) else { return nil }
        guard !(includeObjectToString && !newInclude) else { return nil }
        let deadChanged = newDead != deadInvokes
        deadInvokes = newDead
        result.deadInvokes = newDead
        if !includeObjectToString && newInclude {
            includeObjectToString = true
            installObjectSites()
        }
        if deadChanged {
            summaryDeadByCaller = reachabilityDeadVariants(newDead)
            for ref in deadSkippedOrder { scan(ref) }
        }
        drain()
        return returnedResult()
    }

    func noteDeadSkipped(_ ref: MethodRef) {
        record(.deadSkipped(ref)) {
        if deadSkipped.insert(ref).inserted { deadSkippedOrder.append(ref) }
        }
    }

    func installObjectSites() {
        // Synthetic site for codegen's manual `toString` dispatch
        // (`String.valueOf(Object)`): any loaded override can be reached.
        if includeObjectToString {
            recordSite(VirtualSite(
                receiverRoot: "java/lang/Object", name: "toString",
                descriptor: "()Ljava/lang/String;", isInterface: false))
            // Runtime helpers dispatch equals, hashCode, and compareTo through
            // the vtable. A call such as Arrays.sort or Optional.equals does not
            // name those overrides in bytecode, so the site has to keep them.
            recordSite(VirtualSite(
                receiverRoot: "java/lang/Object", name: "equals",
                descriptor: "(Ljava/lang/Object;)Z", isInterface: false))
            recordSite(VirtualSite(
                receiverRoot: "java/lang/Object", name: "hashCode",
                descriptor: "()I", isInterface: false))
            recordSite(VirtualSite(
                receiverRoot: "java/lang/Object", name: "compareTo",
                descriptor: "(Ljava/lang/Object;)I", isInterface: false))
        }
    }

    private func makeRules() {
        // The session owns the rules: a method given as it is would hold the
        // session strongly, and every class it loaded, for good.
        rules = FrameworkRules(
            ensureLoaded: { [unowned self] in self.ensureLoaded($0) },
            noteClass: { [unowned self] in self.noteClass($0) },
            noteCall: { [unowned self] in self.noteCall($0) },
            noteMemberTypes: { [unowned self] in self.noteMemberTypes(of: $0) },
            insertNamedClass: { [unowned self] in self.insertNamedClass($0) },
            insertNamedPlatformInterface: { [unowned self] in self.insertNamedPlatformInterface($0) },
            insertSetterClass: { [unowned self] in self.insertSetterClass($0) },
            recordReflectedExternalMethod: { [unowned self] in self.recordReflectedExternalMethod($0, $1) },
            classNamed: { [unowned self] in self.hierarchy.classes[$0] }, isLoaded: { [unowned self] in self.hierarchy.isLoaded($0) },
            orderedInterfaces: { [unowned self] in self.orderedInterfaces(of: $0) },
            superclassChain: { [unowned self] in self.superChain(of: $0) },
            keepsNamedConstructors: keepsNamedConstructors, sameArchive: sameArchive)
    }

    func start() {
        let started = Date()
        defer { summaryStore?.startSeconds += Date().timeIntervalSince(started) }
        makeRules()
        if includeObjectToString { installObjectSites() }
        for entry in entries {
            noteInitialized(entry.className)
            enqueue(entry)
        }
        for type in expressions.types.sorted() { keepExpressionType(type) }
        for hint in hints where hint.condition == nil { follow(hint) }
    }

    func drain() {
        let started = Date()
        defer { summaryStore?.drainSeconds += Date().timeIntervalSince(started) }
        while true {
            if let next = queue.popLast() {
                scan(next)
            } else if let next = reflectionQueue.popLast() {
                queuedReflection.remove(next)
                if followedReflection.insert(next).inserted { followReflection(next) }
            } else if let next = conditional.popLast() {
                follow(next)
            } else if let next = annotated.popLast() {
                noteAnnotations(of: next)
            } else if let next = signed.popLast() {
                noteSignatures(of: next)
            } else if let name = pendingMemberTypeRetries.popLast() {
                pendingMemberTypeRetrySet.remove(name)
                noteMemberTypes(of: name)
            } else if let name = pendingNotes.popLast() {
                pendingNoteSet.remove(name)
                noteClass(name)
            } else if let ref = pendingRescans.popLast() {
                pendingRescanSet.remove(ref)
                scanForced(ref)
            } else if retryThrowableCopies {
                retryThrowableCopies = false
                if usesThreadPool {
                    for name in result.initializedClasses.sorted() { keepCopyConstructor(of: name) }
                }
            } else if listsMembers {
                listsMembers = false
                for name in classesWithMembers where !hierarchy.isLoaded(name) {
                    let member = MemberClass.prefix + name
                    generatedMemberClasses[name] = member
                    noteClass(member)
                }
            } else if !pendingSearchedMethodNames.isEmpty || !pendingSearchedObjectTypes.isEmpty {
                flushSearchedMethods()
            } else {
                guard keepsNamedConstructors, result.makesProxies else { return }
                // Reflection answers with all methods of an interface or with
                // none, so the types of all of them have to be there.
                let interfaces = proxiedPlatformInterfaces(
                    of: entryClasses.union(result.namedClasses), making: entries, in: result,
                    classes: hierarchy.classes.all)
                let types = interfaces.subtracting(result.proxiedPlatformInterfaces).sorted().flatMap {
                    hierarchy.classes[$0]?.methods.flatMap { signatureClasses(of: $0.descriptor) } ?? []
                }
                result.proxiedPlatformInterfaces = interfaces
                if types.isEmpty { return }
                for type in types { noteClass(type) }
            }
        }
    }


    func ensureLoaded(_ name: String) {
        record(.ensureLoaded(name)) {
        ensureLoaded(name, asShell: false)
        }
    }

    private func ensureLoaded(_ name: String, asShell: Bool) {
        guard !hierarchy.isLoaded(name), name != printStreamClass || makesPrintStreams else { return }
        var loadedFile: ClassFile?
        if let loadClass { loadedFile = try? loadClass(name) }
        if loadedFile == nil, asShell, let loadShell { loadedFile = try? loadShell(name) }
        guard let classFile = loadedFile else { return }
        hierarchy.add(classFile)
        if reads != nil || summaryRecording != nil { loadedByScan.insert(name) }
        if let member = generatedMemberClasses.removeValue(forKey: name),
            result.classes.remove(member) != nil
        {
            classOrder.removeAll { $0 == member }
            result.initializedClasses.remove(member)
            result.classesWithObjects.remove(member)
            result.namedClasses.remove(member)
            result.classesOfJDK.remove(member)
            signed.removeAll { $0 == member }
            annotated.removeAll { $0 == member }
        }
        retryThrowableCopies = true
        if deferredMemberTypes.remove(name) != nil {
            if pendingMemberTypeRetrySet.insert(name).inserted { pendingMemberTypeRetries.append(name) }
        }
        if missingNamedTypes.remove(name) != nil {
            loadedMissingNamedTypes.insert(name)
        }
        if result.externalClasses.remove(name) != nil { queuePendingNote(name) }
        if let waiting = pendingExternalCallers.removeValue(forKey: name), !waiting.isEmpty {
            for caller in waiting.sorted(by: {
                ($0.className, $0.name, $0.descriptor) < ($1.className, $1.name, $1.descriptor)
            }) { queueRescan(caller) }
        }
        for pending in pendingReflection.removeValue(forKey: name) ?? [] {
            if followedReflection.contains(pending) || queuedReflection.contains(pending) { continue }
            queuedReflection.insert(pending)
            reflectionQueue.append(pending)
        }
        // A loaded class can extend a chain that was external before.
        resolveCache.removeAll(keepingCapacity: true)
        superChainCache.removeAll(keepingCapacity: true)
        interfacesCache.removeAll(keepingCapacity: true)
        ancestorsCache.removeAll(keepingCapacity: true)
        // Method resolution walks the superclass and interface chains, and
        // layout reads inherited fields. Load those shells when a class is
        // loaded just to resolve a call as well as when it is reachable.
        if let superName = classFile.superClass { ensureLoaded(superName, asShell: true) }
        for interface in classFile.interfaces { ensureLoaded(interface, asShell: true) }
    }

    @inline(__always) func resolveMethod(
        in className: String, name: String, descriptor: String, kind: InvokeKind
    ) -> ResolvedMethod {
        let key = ResolveKey(className: className, name: name, descriptor: descriptor, kind: kind)
        if reads == nil, let hit = resolveCache[key] { return hit }
        let result = hierarchy.method(in: className, name: name, descriptor: descriptor, kind: kind)
        resolveCache[key] = result
        return result
    }

    @inline(__always) func superChain(of name: String) -> [String] {
        if reads == nil, let hit = superChainCache[name] { return hit }
        let chain = hierarchy.superclassChain(of: name)
        superChainCache[name] = chain
        return chain
    }

    @inline(__always) func orderedInterfaces(of name: String) -> [String] {
        if reads == nil, let hit = interfacesCache[name] { return hit }
        let chain = hierarchy.orderedInterfaces(of: name)
        interfacesCache[name] = chain
        return chain
    }

    func ancestors(of name: String) -> [String] {
        if reads == nil, let cached = ancestorsCache[name] { return cached }
        var out = [name]
        var current: String? = name
        while let cls = current, hierarchy.isLoaded(cls) {
            if let superName = hierarchy.superclassName(of: cls) {
                out.append(superName)
                current = superName
            } else {
                break
            }
        }
        out += orderedInterfaces(of: name)
        ancestorsCache[name] = out
        return out
    }

    func noteMemberClasses(of name: String) {
        guard !isPlatformClassName(name) else { return }
        for member in hierarchy.classes[name]?.memberClasses ?? [] { noteClass(member) }
    }

    /// Whether the program asks for the member classes that a class inherits.
    var readsInheritedClasses = false

    func noteInheritedClasses(of name: String) {
        guard !isPlatformClassName(name) else { return }
        for parent in hierarchy.superclassChain(of: name) where isPlatformClassName(parent) {
            for member in hierarchy.classes[parent]?.memberClasses ?? [] { noteClass(member) }
        }
    }

    /// Whether reflection calls methods that the class of the object can
    /// override, as `invokespecial` does. `followed` has the hints before that.
    var callsExactly = false
    var followed: [ReachabilityHint] = []

    /// A proxy can answer with a default method, and no class has it then.
    func noteDefaultMethods(of name: String) {
        guard !isPlatformClassName(name), let file = hierarchy.classes[name], file.accessFlags & 0x2200 == 0x0200 else { return }
        for method in file.methods where method.code != nil && method.accessFlags & 0x000A == 0 {
            noteCall(MethodRef(className: name, name: method.name, descriptor: method.descriptor))
        }
    }

    /// The program asks for the classes that a sealed one permits.
    func notePermittedClasses(of name: String) {
        for permitted in hierarchy.classes[name]?.permittedSubclasses ?? [] { noteClass(permitted) }
    }

    /// The program asks for the classes of a nest.
    var readsNestMembers = false
    func noteNestMembers(of name: String) {
        guard !isPlatformClassName(name) else { return }
        for member in hierarchy.classes[name]?.nestMembers ?? [] { noteClass(member) }
    }

    /// The program asks for the annotations of types that declarations name.
    var readsTypeAnnotations = false

    /// Keep the annotation types and the values of a class's annotations.
    func noteAnnotations(of name: String) {
        guard !isPlatformClassName(name), let classFile = hierarchy.classes[name] else { return }
        let names = AnnotationReflection.names(in: classFile, readsTypes: readsTypeAnnotations)
        func present(_ names: Set<String>) -> [String] {
            names.sorted().filter { ensureLoaded($0); return hierarchy.isLoaded($0) }
        }
        for type in present(names.types) { noteClass(type) }
        for type in present(names.enums) { noteInitialized(type) }
        for type in present(names.classes) {
            noteClass(type)
            rules.keepConstructors(of: type)
        }
    }

    /// `ServiceLoader` makes the providers of a service that files of the
    /// inputs name. The program has the service itself if it asks for one.

    func keepProviders(of service: String) {
        for provider in serviceProviders[service] ?? [] { keepProvider(provider) }
    }

    func keepProvider(_ provider: String) {
        ensureLoaded(provider)
        guard let file = hierarchy.classes[provider] else { return }
        noteClass(provider)
        let constructor = MethodRef(className: provider, name: "<init>", descriptor: "()V")
        guard file.accessFlags & 0x0400 == 0,
            file.methods.contains(where: {
                $0.name == constructor.name && $0.descriptor == constructor.descriptor && $0.accessFlags & 0x0001 != 0
            })
        else { return }
        result.serviceProviders.insert(provider)
        noteCall(constructor)
    }

    /// Keep the methods of the JDK that expressions name, on every public class
    /// that the program has. Spring calls an override in any other class
    /// through the public class or interface that declares it.
    func keepExpressionMethods(of name: String, names: Set<String>? = nil) {
        guard name.hasPrefix("java/") || name.hasPrefix("javax/"), let file = hierarchy.classes[name],
            (file.nesting?.accessFlags ?? file.accessFlags) & 0x0001 != 0
        else { return }
        let wanted = names ?? expressions.methods
        let isInterface = file.accessFlags & 0x0200 != 0
        for method in file.methods
        where method.accessFlags & 0x0001 != 0 && wanted.contains(method.name) {
            result.classesOfExpressions.insert(name)
            if method.accessFlags & 0x0008 == 0 {
                recordSite(VirtualSite(
                    receiverRoot: name, name: method.name, descriptor: method.descriptor, isInterface: isInterface))
            }
            noteCall(MethodRef(className: name, name: method.name, descriptor: method.descriptor))
        }
    }

    /// Keep a class that expressions name: its static fields, and its
    /// constructors for `new`.
    func keepExpressionType(_ name: String) {
        guard isPlatformClassName(name) else { return }
        ensureLoaded(name)
        guard let file = hierarchy.classes[name] else {
            // An expression can write a dot before the name of a member class.
            if let slash = name.lastIndex(of: "/"),
                name[..<slash].split(separator: "/").last?.first?.isUppercase == true
            {
                keepExpressionType(name.replacingCharacters(in: slash ... slash, with: "$"))
            }
            return
        }
        noteInitialized(name)
        result.classesOfJDK.insert(name)
        guard file.accessFlags & 0x0400 == 0 else { return }
        for method in file.methods where method.name == "<init>" && method.accessFlags & 0x0001 != 0 {
            noteCall(MethodRef(className: name, name: method.name, descriptor: method.descriptor))
        }
    }

    func notePackage(of name: String) {
        guard let slash = name.lastIndex(of: "/"), !name.hasSuffix("/package-info") else { return }
        noteClass(name[...slash] + "package-info")
    }

    /// The classes that the program looks for by a constant name.
    func noteClass(_ name: String) {
        record(.noteClass(name)) {
        if result.classes.contains(name) {
            // A class noted again (common while replaying method summaries)
            // needs no loading or rule work. Only a deferred signature read
            // can still have work for it.
            if !isReadingSignatures, knownBySignature.remove(name) != nil { signed.append(name) }
            return
        }
        if !usesThreadPool, ThreadPoolUse.isPool(name) { noteThreadPool() }
        ensureLoaded(name)
        if hierarchy.isLoaded(name) {
            // Frameworks ask whether a thread is virtual through reflection
            // or a method handle; the body is one check of BaseVirtualThread.
            if name == "java/lang/Thread", !notedThreadIsVirtual {
                notedThreadIsVirtual = true
                noteCall(MethodRef(className: name, name: "isVirtual", descriptor: "()Z"))
            }
            if !isReadingSignatures, knownBySignature.remove(name) != nil { signed.append(name) }
            if result.classes.insert(name).inserted {
                classOrder.append(name)
                if isReadingSignatures { knownBySignature.insert(name) }
                if result.readsGenerics { signed.append(name) }
                conditional += hintsByCondition[name] ?? []
                if namedByText.contains(name) { noteInitialized(name) }
                if usesPackages { notePackage(of: name) }
                // The loaders of the runtime have the methods of this class.
                if name == "java/lang/ClassLoader" { noteObjects(of: name, evenIfAbstract: true) }
                if keepsNamedConstructors, !isPlatformClassName(name) { noteTexts(of: name) }
                if name == "java/util/logging/LogManager" {
                    for made in logManagerObjects where result.classesOfJDK.insert(made).inserted {
                        noteCall(MethodRef(className: made, name: "<init>", descriptor: "()V"))
                    }
                }
                if !analyzedSpringBeans.contains(name), let file = hierarchy.classes[name],
                    file.attributes.contains(where: { $0.name == "RuntimeVisibleAnnotations" })
                        || file.methods.contains(where: { method in
                            method.attributes.contains { $0.name == "RuntimeVisibleAnnotations" }
                        })
                {
                    rules.rootHandlerMethods(of: name)
                }
                rules.keepThymeleafExpressionType(of: name)
                rules.keepJacksonAccessors(of: name)
                rules.keepSpringDataRepositoryMethods(of: name)
                keepSerializationConstructor(of: name)
                keepSerializationHooks(of: name)
                if readsAnnotations || readsTypeAnnotations { annotated.append(name) }
                if readsMemberClasses { noteMemberClasses(of: name) }
                if readsInheritedClasses { noteInheritedClasses(of: name) }
                if readsPermittedClasses { notePermittedClasses(of: name) }
                if readsNestMembers { noteNestMembers(of: name) }
                if callsExactly { noteDefaultMethods(of: name) }
                if loadsServices { keepProviders(of: name) }
                noteManagementBean(name)
                // Register for override matching, and keep the superinterface
                // chain loaded. Codegen resolves NavigableMap.clear by walking
                // SortedMap, SequencedMap, and Map. A missing middle class
                // makes that lookup fail even though Map declares clear.
                if let superName = hierarchy.superclassName(of: name) {
                    if superName == printStreamClass { notePrintStreams() }
                    noteClass(superName)
                    if !isPlatformClassName(name) { keepSecurityService(name) }
                }
                for interface in hierarchy.directInterfaces(of: name) {
                    noteClass(interface)
                }
                if let cf = hierarchy.classes[name],
                    cf.interfaces.contains("java/lang/reflect/InvocationHandler"),
                    let method = cf.methods.first(where: {
                        $0.name == "invoke"
                            && $0.descriptor
                            == "(Ljava/lang/Object;Ljava/lang/reflect/Method;[Ljava/lang/Object;)Ljava/lang/Object;"
                            && $0.code != nil
                    })
                {
                    let ref = MethodRef(
                        className: name, name: method.name, descriptor: method.descriptor)
                    if result.methods.insert(ref).inserted {
                        queue.append(ref)
                    }
                }
                if !expressions.methods.isEmpty { keepExpressionMethods(of: name) }
                if !externalOwnerSites { noteObjects(of: name) }
            }
        } else {
            result.externalClasses.insert(name)
        }
        }
    }

    /// A provider names the classes of its services, such as a `CipherSpi`,
    /// and `Provider.Service` makes the objects.
    func keepSecurityService(_ name: String) {
        var current = hierarchy.superclassName(of: name)
        while let base = current, base != "java/lang/Object" {
            if base.hasSuffix("Spi"), base.hasPrefix("java/security/") || base.hasPrefix("javax/crypto/") {
                var hint = ReachabilityHint(type: name)
                hint.publicConstructors = true
                return follow(hint)
            }
            current = hierarchy.superclassName(of: base)
        }
    }

    /// Keep the custom serialization methods declared by a reachable
    /// serializable class: its hooks, Externalizable methods and no-argument
    /// constructor, and a record's canonical constructor. Only the object
    /// streams call them, so a class waits until the program makes one. There
    /// are objects of an abstract class only if it has a subclass that isn't.
    func keepSerializationHooks(of name: String, asSuperclass: Bool = false) {
        guard makesObjectStreams else {
            serializableLater.append(name)
            return
        }
        guard let file = hierarchy.classes[name], file.accessFlags & 0x0200 == 0,
            asSuperclass || file.accessFlags & 0x0400 == 0,
            implementsSerializationInterface(name, "java/io/Serializable"),
            // Beans look for classes that extend `Component`, but AWT does not run, so there is
            // none to write or read.
            !name.hasPrefix("java/awt/")
        else { return }
        if !asSuperclass {
            for base in ancestors(of: name) where (hierarchy.classes[base]?.accessFlags ?? 0) & 0x0400 != 0 {
                keepSerializationHooks(of: base, asSuperclass: true)
            }
        }
        if file.superClass == "java/lang/Record" {
            let fields = file.fields.filter { $0.accessFlags & 0x0088 == 0 }
            let descriptor = "(" + fields.map(\.descriptor).joined() + ")V"
            if file.methods.contains(where: {
                $0.name == "<init>" && $0.descriptor == descriptor && $0.code != nil
            }) {
                noteCall(MethodRef(className: name, name: "<init>", descriptor: descriptor))
            }
            return
        }
        for method in file.methods where method.code != nil {
            let keep: Bool
            switch (method.name, method.descriptor) {
            case ("writeObject", "(Ljava/io/ObjectOutputStream;)V"),
                ("readObject", "(Ljava/io/ObjectInputStream;)V"),
                ("readObjectNoData", "()V"),
                ("writeReplace", "()Ljava/lang/Object;"),
                ("readResolve", "()Ljava/lang/Object;"):
                keep = true
            default:
                keep = false
            }
            if keep {
                noteCall(MethodRef(className: name, name: method.name, descriptor: method.descriptor))
            }
        }
        if implementsSerializationInterface(name, "java/io/Externalizable") {
            for method in file.methods where method.code != nil {
                if (method.name == "writeExternal" && method.descriptor == "(Ljava/io/ObjectOutput;)V")
                    || (method.name == "readExternal" && method.descriptor == "(Ljava/io/ObjectInput;)V")
                {
                    noteCall(MethodRef(className: name, name: method.name, descriptor: method.descriptor))
                }
            }
            if file.methods.contains(where: {
                $0.name == "<init>" && $0.descriptor == "()V" && $0.code != nil
            }) {
                noteCall(MethodRef(className: name, name: "<init>", descriptor: "()V"))
            }
        }
    }

    /// Deserialization allocates a serializable class without running its own
    /// constructors, then invokes the no-argument constructor of its first
    /// non-serializable superclass. Keep that constructor in the image.
    func implementsSerializationInterface(_ name: String, _ target: String) -> Bool {
        var seen = Set<String>()
        func visit(_ current: String) -> Bool {
            guard seen.insert(current).inserted else { return false }
            if current == target { return true }
            ensureLoaded(current)
            guard let file = hierarchy.classes[current] else { return false }
            if file.interfaces.contains(target) { return true }
            for interface in file.interfaces where visit(interface) { return true }
            if let superName = file.superClass, visit(superName) { return true }
            return false
        }
        return visit(name)
    }

    func keepSerializationConstructor(of name: String) {
        guard let file = hierarchy.classes[name], file.accessFlags & 0x0600 == 0,
            implementsSerializationInterface(name, "java/io/Serializable")
        else { return }
        var current = name
        while let superName = hierarchy.classes[current]?.superClass {
            ensureLoaded(superName)
            if implementsSerializationInterface(superName, "java/io/Serializable") {
                current = superName
                continue
            }
            guard superName != "java/lang/Object", superName != "java/lang/Record" else { return }
            guard serializationConstructorsKept.insert(superName).inserted else { return }
            guard let first = hierarchy.classes[superName],
                first.methods.contains(where: {
                    $0.name == "<init>" && $0.descriptor == "()V" && $0.code != nil
                })
            else { return }
            noteCall(MethodRef(className: superName, name: "<init>", descriptor: "()V"))
            return
        }
    }

    /// The program can have objects of this class, so a virtual call can reach
    /// the methods they have. A class without objects answers no call, however
    /// often the program names it. The users of a library can make objects of
    /// any of its classes, so there every class counts.
    func noteObjects(of name: String, evenIfAbstract: Bool = false) {
        record(.noteObjects(name, evenIfAbstract)) {
        if result.classesWithObjects.contains(name) {
            if result.classes.contains(name) {
                if !isReadingSignatures, knownBySignature.remove(name) != nil { signed.append(name) }
                return
            }
            noteClass(name)
            return
        }
        noteClass(name)
        guard let file = hierarchy.classes[name], evenIfAbstract || file.accessFlags & 0x0400 == 0 || !externalOwnerSites,
            result.classesWithObjects.insert(name).inserted
        else { return }
        sortedObjectTypesDirty = true
        if !searchedMethods.isEmpty { pendingSearchedObjectTypes.insert(name) }
        if let finalize = finalizeOverride(of: name, hierarchy: hierarchy) {
            if !finalizerSupportAdded {
                finalizerSupportAdded = true
                enqueue(MethodRef(
                    className: "java/lang/ref/ReferenceMethods", name: "registerFinalizer",
                    descriptor: "(Ljava/lang/Object;)V"))
            }
            enqueue(finalize)
        }
        if keepsNamedConstructors { keepAnnotatedMethods(of: name) }
        keepLibraryOverrides(of: name)
        // The walk stops at a superclass that is not loaded, such as
        // `java/lang/Record`, but every object is an `Object`.
        var seen = Set<String>()
        for root in ancestors(of: name) + ["java/lang/Object"] where seen.insert(root).inserted {
            objectsByRoot[root, default: []].append(name)
            for site in sitesByRoot[root] ?? [] {
                keepTarget(of: site, in: name)
            }
        }
        }
    }

    /// The code of a precompiled library is not read, so it can call any
    /// method that a class of the program takes over from a library type.
    private func keepLibraryOverrides(of name: String) {
        // Only the classes made from library metadata have no version.
        func isLibrary(_ type: String) -> Bool { hierarchy.classes[type]?.majorVersion == 0 }
        guard !isLibrary(name) else { return }
        for type in ancestors(of: name) where isLibrary(type) {
            guard let file = hierarchy.classes[type] else { continue }
            // Neither static, private, nor a constructor or initializer.
            for method in file.methods where method.accessFlags & 0x000a == 0 && !method.name.hasPrefix("<") {
                keepTarget(
                    of: VirtualSite(
                        receiverRoot: type, name: method.name, descriptor: method.descriptor,
                        isInterface: hierarchy.isInterface(type)),
                    in: name)
            }
        }
    }

    // `Enum.valueOf(type, name)` initializes the enum its class token names,
    // as do `getEnumConstants` and the sets and maps of enum constants,
    // so that enum's `<clinit>` must be compiled. Tokens alone do not
    // initialize, so they wait here until such a call is reachable.

    func isEnumType(_ name: String) -> Bool {
        (hierarchy.classes[name]?.accessFlags ?? 0) & 0x4000 != 0
    }

    func noteEnumToken(_ name: String) {
        record(.noteEnumToken(name)) {
        guard isEnumType(name) else { return }
        if reachesEnumLookup {
            noteInitialized(name)
        } else {
            enumTokens.insert(name)
        }
        }
    }

    func noteEnumLookup(caller: MethodRef) {
        // All that counts about the caller is whether it is an enum's own
        // `valueOf(String)`, and others are recorded as one method.
        let isOwnValueOf = caller.name == "valueOf"
            && caller.descriptor == "(Ljava/lang/String;)L\(caller.className);"
        let caller = isOwnValueOf ? caller : MethodRef(className: applicationCaller, name: "", descriptor: "")
        record(.noteEnumLookup(caller)) {
        // An enum's own `valueOf(String)` passes its own token, and calling
        // it already initialized the class.
        if isEnumType(caller.className), caller.name == "valueOf",
            caller.descriptor == "(Ljava/lang/String;)L\(caller.className);"
        {
            return
        }
        guard !reachesEnumLookup else { return }
        reachesEnumLookup = true
        for name in enumTokens.sorted() { noteInitialized(name) }
        enumTokens = []
        }
    }

    /// The classes in a descriptor, including arrays and member classes.
    func descriptorClassNames(_ descriptor: String) -> [String] {
        descriptor.split(separator: ";").compactMap { part in
            part.firstIndex(of: "L").map { String(part[part.index(after: $0)...]) }
        }
    }

    /// Reflection on a class resolves the classes in its members' descriptors
    /// and signatures, even when no bytecode names them.
    func noteMemberTypes(of name: String) {
        record(.noteMemberTypes(name)) {
        guard !notedMemberTypes.contains(name) else { return }
        ensureLoaded(name)
        guard let file = hierarchy.classes[name],
            notedMemberTypes.insert(name).inserted
        else {
            if hierarchy.classes[name] == nil { deferredMemberTypes.insert(name) }
            return
        }
        var names = Set<String>()
        for field in file.fields { names.formUnion(descriptorClassNames(field.descriptor)) }
        for method in file.methods { names.formUnion(descriptorClassNames(method.descriptor)) }
        names.formUnion(file.classesInSignatures(ofMembers: true))
        for type in names.sorted() where type != name {
            ensureLoaded(type)
            if hierarchy.isLoaded(type) {
                noteClass(type)
                result.namedClasses.insert(type)
            } else {
                missingNamedTypes.insert(type)
            }
        }
        }
    }

    private func methodNameBuckets(of file: ClassFile) -> [String: [Int]] {
        if let cached = methodNameIndex[file.thisClass] { return cached }
        var built: [String: [Int]] = [:]
        for (index, method) in file.methods.enumerated() {
            built[method.name, default: []].append(index)
        }
        methodNameIndex[file.thisClass] = built
        return built
    }

    private func methodIndices(of file: ClassFile, name: String) -> [Int]? {
        methodNameBuckets(of: file)[name]
    }

    /// `makesObjects` is false when only a static member is used.
    /// See `ReachabilityHint`. A class that metadata names can be found by
    /// name, which runs its initializer.
    func follow(_ hint: ReachabilityHint) {
        record(.follow(hint)) {
        if hint.type.isEmpty {
            if hint.requestsResources { result.findsResources = true }
            for interface in hint.proxyInterfaces {
                ensureLoaded(interface)
                guard hierarchy.isLoaded(interface) else { continue }
                noteClass(interface)
                result.namedClasses.insert(interface)
                if isPlatformClassName(interface) { result.namedPlatformInterfaces.insert(interface) }
                result.makesProxies = true
            }
            return
        }
        if !callsExactly { followed.append(hint) }
        if isPlatformClassName(hint.type) {
            var names = Set(hint.methods.map(\.name))
            if hint.allConstructors || hint.publicConstructors { names.insert("<init>") }
            if !names.isEmpty { result.namedMembers[hint.type, default: []].formUnion(names) }
        }
        ensureLoaded(hint.type)
        guard hierarchy.isLoaded(hint.type) else { return }
        noteMemberTypes(of: hint.type)
        if let source = hint.source {
            let target = ReflectionTarget.type(hint.type)
            let origin = ReflectionOrigin("reflection metadata", source: source)
            let requirement = ReflectionRequirement(target, hint.presentOnly ? .discovery : .introspection)
            addReflectionRequirement(requirement, origin)
        }
        if hint.presentOnly {
            noteClass(hint.type)
            result.namedClasses.insert(hint.type)
            return
        }
        if hint.source == nil { noteInitialized(hint.type, makesObjects: false) }
        result.namedClasses.insert(hint.type)
        if hint.relatedClasses, let file = hierarchy.classes[hint.type] {
            for name in file.memberClasses + file.permittedSubclasses + file.nestMembers {
                ensureLoaded(name)
                guard hierarchy.isLoaded(name) else { continue }
                noteClass(name)
                result.namedClasses.insert(name)
            }
        }
        if hint.allocates { noteObjects(of: hint.type) }
        if hint.allConstructors { rules.rootConfigurationMethods(of: hint.type) }
        if hint.allFields || hint.publicFields || !hint.fields.isEmpty {
            let names = Set(hint.fields)
            let origin = ReflectionOrigin("reflection metadata", source: hint.source)
            for owner in ancestors(of: hint.type) {
                guard let file = hierarchy.classes[owner] else { continue }
                for field in file.fields {
                    let isPublic = field.accessFlags & 0x0001 != 0
                    let chosen = hint.allFields || (hint.publicFields && isPublic) || names.contains(field.name)
                    guard chosen else { continue }
                    result.namedClasses.insert(owner)
                    addReflectionRequirement(
                        ReflectionRequirement(
                            .field(owner: owner, name: field.name, descriptor: field.descriptor), .fieldAccess),
                        origin)
                }
            }
        }
        guard hint.allConstructors || hint.publicConstructors || hint.allMethods || hint.publicMethods
            || !hint.methods.isEmpty
        else { return }
        var found = Set<String>()
        let methodIndex: [String: [ReachabilityHint.Method]]? = hint.methods.count > 2
            ? Dictionary(grouping: hint.methods, by: { $0.name }) : nil
        let onlyNamedMethods = methodIndex != nil && !hint.allConstructors && !hint.publicConstructors
            && !hint.allMethods && !hint.publicMethods
        for owner in ancestors(of: hint.type) {
            guard let file = hierarchy.classes[owner] else { continue }
            let inherited = owner != hint.type
            func process(_ method: MethodInfo) {
                guard !hint.methodsArePublic || method.accessFlags & 0x0001 != 0 else { return }
                guard found.insert(method.name + method.descriptor).inserted else { return }
                if !isPlatformClassName(owner) { result.namedClasses.insert(owner) }
                if let source = hint.source {
                    let ref = MethodRef(className: owner, name: method.name, descriptor: method.descriptor)
                    let action: ReflectionCapability = method.name == "<init>" ? .construction : .invocation
                    addReflectionRequirement(
                        ReflectionRequirement(.method(ref), action),
                        ReflectionOrigin("reflection metadata", source: source))
                }
                if method.name != "<init>", method.accessFlags & 0x000A == 0 {
                    recordSite(VirtualSite(
                        receiverRoot: hint.type, name: method.name, descriptor: method.descriptor,
                        isInterface: hierarchy.isInterface(hint.type)))
                    if callsExactly, !isPlatformClassName(owner), method.accessFlags & 0x0400 == 0 {
                        noteCall(MethodRef(className: owner, name: method.name, descriptor: method.descriptor))
                    }
                } else if method.name != "<init>" || file.accessFlags & 0x0400 == 0 {
                    let ref = MethodRef(className: owner, name: method.name, descriptor: method.descriptor)
                    // The runtime has something else for a private method that it
                    // hooks, and nothing outside the JDK can call that.
                    if method.accessFlags & 0x0002 != 0, isPlatformClassName(owner), skipBody?(ref, method) == true,
                        !isReplacedMethod(owner: owner, name: method.name)
                    { return }
                    noteCall(ref)
                }
            }
            if onlyNamedMethods, let methodIndex {
                var selected = Set<Int>()
                let buckets = methodNameBuckets(of: file)
                func choose(_ indices: [Int], _ candidates: [ReachabilityHint.Method]) {
                    for index in indices {
                        let method = file.methods[index]
                        if method.name == "<clinit>" || (inherited && method.name == "<init>") { continue }
                        if candidates.contains(where: {
                            $0.parameters.map(method.descriptor.hasPrefix) != false
                        }) {
                            selected.insert(index)
                        }
                    }
                }
                if buckets.count <= methodIndex.count {
                    for (name, indices) in buckets {
                        guard let candidates = methodIndex[name] else { continue }
                        choose(indices, candidates)
                    }
                } else {
                    for (name, candidates) in methodIndex {
                        guard let indices = buckets[name] else { continue }
                        choose(indices, candidates)
                    }
                }
                for index in selected.sorted() { process(file.methods[index]) }
            } else {
                for method in file.methods
                where hintIncludes(hint, methodIndex, method, inherited: inherited)
                {
                    process(method)
                }
            }
        }
        }
    }

    /// Keep the types in the generic signatures of a class, so that reflection
    /// can answer with them. A type whose superclass or interface is missing
    /// counts as missing itself, as on the JVM.
    func noteSignatures(of name: String) {
        guard let file = hierarchy.classes[name] else { return }
        isReadingSignatures = true
        defer { isReadingSignatures = false }
        for type in file.classesInSignatures(ofMembers: !knownBySignature.contains(name))
        where !result.classes.contains(type) && isComplete(type) {
            noteClass(type)
        }
    }

    func isComplete(_ name: String) -> Bool {
        ensureLoaded(name)
        guard let file = hierarchy.classes[name] else { return isPlatformClassName(name) && hierarchy.isLoaded(name) }
        return ([file.superClass].compactMap { $0 } + file.interfaces).allSatisfy {
            $0 == "java/lang/Object" || result.classes.contains($0) || isComplete($0)
        }
    }

    func noteSearchedMethod(_ name: String) {
        record(.noteSearchedMethod(name)) {
        guard searchedMethods.insert(name).inserted else { return }
        pendingSearchedMethodNames.insert(name)
        }
    }

    /// Apply newly found searched method names and object types together.
    /// Calling `follow` once per type per batch avoids multiplying every new
    /// method name by every class that already has objects, and passing only
    /// the names that are new in this batch keeps per-type diffs small.
    private func flushSearchedMethods() {
        guard !pendingSearchedMethodNames.isEmpty || !pendingSearchedObjectTypes.isEmpty else { return }
        if sortedObjectTypesDirty {
            sortedObjectTypes = result.classesWithObjects.sorted()
            sortedObjectTypesDirty = false
        }
        let newNames = pendingSearchedMethodNames
        let newTypes = pendingSearchedObjectTypes
        pendingSearchedMethodNames.removeAll(keepingCapacity: true)
        pendingSearchedObjectTypes.removeAll(keepingCapacity: true)
        for type in sortedObjectTypes {
            if newTypes.contains(type) {
                keepSearchedMethods(searchedMethods, of: type)
            } else if !newNames.isEmpty {
                keepSearchedMethods(newNames, of: type)
            }
        }
    }

    /// An annotation that a program can see on a method is there for code that
    /// finds the method by it, and often calls it. The ones of the JDK, such as
    /// `Deprecated`, are for people and tools. A class that stands in for an
    /// annotation, as JAXB has them, is read like one, member by member.
    func keepAnnotatedMethods(of name: String) {
        // The supertypes may not be loaded yet.
        var pending = [name]
        while let owner = pending.popLast() {
            guard !isPlatformClassName(owner), ownersOfAnnotated.insert(owner).inserted else { continue }
            ensureLoaded(owner)
            guard let file = hierarchy.classes[owner] else { continue }
            pending += [file.superClass].compactMap { $0 } + file.interfaces
            let isAnnotation = file.accessFlags & 0x2000 != 0
            for method in file.methods where method.accessFlags & 0x0008 == 0 && method.name != "<init>" {
                let annotations = try? runtimeAnnotations(of: method.attributes, pool: file.pool, source: owner)
                guard isAnnotation || annotations?.contains(where: { !isPlatformClassName($0.type) }) == true
                else { continue }
                result.namedClasses.insert(owner)
                recordSite(VirtualSite(
                    receiverRoot: owner, name: method.name, descriptor: method.descriptor,
                    isInterface: hierarchy.isInterface(owner)))
            }
        }
    }

    /// Remembers a call that passes a text, in case the method that it reaches
    /// looks for a method of this name. Which method that is depends on the
    /// object, so only the name and the types count.
    func noteTextCall(_ target: MemberTarget, at offset: Int, in caller: MethodRef) {
        guard keepsNamedConstructors, target.descriptor.contains("Ljava/lang/String;"),
            !isPlatformClassName(target.owner), !isPlatformClassName(caller.className)
        else { return }
        record(.textCall(owner: target.owner, name: target.name, descriptor: target.descriptor, offset: offset)) {
            let key = target.name + target.descriptor
            let call = TextCall(owner: target.owner, caller: caller, offset: offset)
            textCalls[key, default: []].append(call)
            for (searcher, slot) in nameArguments[key] ?? [] { followName(slot, to: searcher, from: call) }
        }
    }

    /// A method looks for a method by this name, which can come from its callers.
    func notePassedName(_ name: PassedName, in ref: MethodRef, _ method: MethodInfo) {
        switch name {
        case .constant(let name): noteSearchedMethod(name)
        case .argument(let slot):
            record(.passedName(slot: slot)) {
                let key = ref.name + ref.descriptor
                guard keepsNamedConstructors, nameArguments[key]?.contains(where: { $0 == (ref, slot) }) != true
                else { return }
                nameArguments[key, default: []].append((ref, slot))
                for call in textCalls[key] ?? [] { followName(slot, to: ref, from: call) }
            }
        }
    }

    /// A call that names another class than the one with the method can reach it
    /// too, but only counts within a library, because others have methods with
    /// the same name and types by chance.
    private func followName(_ slot: Int, to searcher: MethodRef, from call: TextCall) {
        let caller = call.caller
        guard call.owner == searcher.className || isSameArchive(searcher.className, caller.className) != false,
            let file = hierarchy.classes[caller.className],
            let method = file.methods.first(where: { $0.name == caller.name && $0.descriptor == caller.descriptor }),
            let name = namePassed(byCallAt: call.offset, slot: slot, in: method, of: file)
        else { return }
        notePassedName(name, in: caller, method)
    }

    /// The names of methods that code picks from all those of a class, to call
    /// them on an object that it knows nothing about.
    func keepSearchedMethods(_ names: Set<String>, of type: String) {
        guard !isPlatformClassName(type) else { return }
        var seen = searchedMethodsByType[type] ?? []
        var added = Set<String>()
        for name in names where !seen.contains(name) { added.insert(name) }
        guard !added.isEmpty else { return }
        seen.formUnion(added)
        searchedMethodsByType[type] = seen
        var hint = ReachabilityHint(type: type)
        hint.methods = added.sorted().map { .init(name: $0, parameters: nil) }
        follow(hint)
    }

    func noteInitialized(_ name: String, makesObjects: Bool = true) {
        record(.noteInitialized(name, makesObjects)) {
        if result.initializedClasses.contains(name) {
            if makesObjects { noteObjects(of: name) }
            return
        }
        noteClass(name)
        guard hierarchy.isLoaded(name) else { return }
        if makesObjects { noteObjects(of: name) }
        if !usesThreadPool, ThreadPoolUse.isTask(name, hierarchy: hierarchy) { noteThreadPool() }
        guard result.initializedClasses.insert(name).inserted else { return }
        // Initializing a class initializes its superclasses first (JVMS §5.5),
        // so their initializers run too.
        enqueueClinit(name)
        // A framework makes the constants of an enum from texts.
        if keepsNamedConstructors, isEnumType(name), !isPlatformClassName(name) {
            var hint = ReachabilityHint(type: name)
            hint.methods = [
                .init(name: "values", parameters: "()"), .init(name: "valueOf", parameters: "(Ljava/lang/String;)"),
            ]
            follow(hint)
        }
        enqueueThrowableOverrides(name)
        if runsPrivilegedActions(name), hierarchy.classes[name]?.interfaces.contains(privilegedExceptionAction) == true {
            noteCall(MethodRef(className: name, name: "run", descriptor: "()Ljava/lang/Object;"))
        }
        if usesThreadPool { keepCopyConstructor(of: name) }
        enqueueInterfaceClinits(of: name)
        var current: String? = name
        while let cls = current, let classFile = hierarchy.classes[cls] {
            current = classFile.superClass
            if let superName = current {
                enqueueInterfaceClinits(of: superName)
                noteClass(superName)
                result.initializedClasses.insert(superName)
                enqueueClinit(superName)
                if usesThreadPool { keepCopyConstructor(of: superName) }
            }
        }
        }
    }

    /// The interfaces of a class that its initialization initializes too.
    func enqueueInterfaceClinits(of name: String) {
        for interface in hierarchy.classes[name]?.interfaces ?? [] { noteClass(interface) }
        for interface in hierarchy.initializedInterfaces(of: name) { enqueueClinit(interface) }
    }

    /// See `needsPrintStreamClass`.
    func notePrintStreams() {
        record(.notePrintStreams) {
        guard !makesPrintStreams else { return }
        makesPrintStreams = true
        for method in printStreamMethods { noteCall(method) }
        }
    }

    /// See `ThreadPoolUse`.

    func noteThreadPool() {
        guard !usesThreadPool else { return }
        usesThreadPool = true
        queue += scansBeforePool
        for name in result.initializedClasses.sorted() { keepCopyConstructor(of: name) }
    }

    /// A thread that waits for a task that failed on another throws a new
    /// exception of the same class, which a constructor with a cause makes, or
    /// else one without parameters.
    func keepCopyConstructor(of name: String) {
        guard let file = hierarchy.classes[name], file.accessFlags & 0x0400 == 0,
            superChain(of: name).contains("java/lang/Throwable")
        else { return }
        let descriptor = ["(Ljava/lang/Throwable;)V", "()V"].first { descriptor in
            file.methods.contains {
                $0.name == "<init>" && $0.descriptor == descriptor && $0.accessFlags & 0x0001 != 0
            }
        }
        guard let descriptor else { return }
        result.copiedThrowables.insert(name)
        noteCall(MethodRef(className: name, name: "<init>", descriptor: descriptor))
    }

    /// The report of an uncaught exception calls these without a call in the
    /// bytecode, and so do the runtime hooks behind `Throwable`'s methods.
    func enqueueThrowableOverrides(_ name: String) {
        let chain = superChain(of: name)
        guard let last = chain.last,
            chain.contains("java/lang/Throwable") || last.hasSuffix("Exception") || last.hasSuffix("Error")
        else { return }
        for cls in chain where cls != "java/lang/Throwable" {
            for method in hierarchy.classes[cls]?.methods ?? [] where method.code != nil {
                switch (method.name, method.descriptor) {
                case ("getMessage", "()Ljava/lang/String;"), ("getLocalizedMessage", "()Ljava/lang/String;"),
                    ("toString", "()Ljava/lang/String;"), ("getCause", "()Ljava/lang/Throwable;"),
                    ("fillInStackTrace", "()Ljava/lang/Throwable;"):
                    enqueue(MethodRef(
                        className: cls, name: method.name, descriptor: method.descriptor))
                default: break
                }
            }
        }
    }

    func enqueueClinit(_ name: String) {
        if hierarchy.classes[name]?.methods.contains(where: {
            $0.name == "<clinit>" && $0.descriptor == "()V"
        }) == true {
            enqueue(MethodRef(className: name, name: "<clinit>", descriptor: "()V"))
        }
    }

    func enqueue(_ ref: MethodRef) {
        record(.enqueue(ref)) {
        guard !result.methods.contains(ref) else { return }
        if hasRuntimeBody(ref) { return }
        if ref.className == "java/math/BigInteger", ref.name.hasPrefix("parallel") { noteThreadPool() }
        guard result.methods.insert(ref).inserted else { return }
        result.foundIn[ref] = scanned
        noteClass(ref.className)
        if ref.name == "<init>", !makesObjectStreams,
            ref.className == "java/io/ObjectOutputStream" || ref.className == "java/io/ObjectInputStream"
        {
            makesObjectStreams = true
            for name in serializableLater { keepSerializationHooks(of: name) }
            serializableLater = []
        }
        if let classFile = hierarchy.classes[ref.className] {
            for interface in classFile.interfaces {
                noteClass(interface)
            }
            if let superName = classFile.superClass {
                noteClass(superName)
            }
        }
        queue.append(ref)
        }
    }

    /// Enqueue the method a metafactory closure calls. Virtual and
    /// interface targets also record a site so overrides are compiled.
    /// Invalid bootstraps are not followed; codegen reports them.
    func followLambda(_ site: LambdaSite) {
        for name in [site.interfaceName] + site.markers { noteObjects(of: name, evenIfAbstract: true) }
        if site.isConstructor || (site.implIsStatic && staticCallInitializes(site.implOwner)) {
            noteInitialized(site.implOwner, makesObjects: site.isConstructor)
        } else {
            noteClass(site.implOwner)
        }
        let kind: InvokeKind =
            site.implIsStatic ? .static
            : site.implKind == 9 ? .interface
            : (site.implKind == 7 || site.isConstructor) ? .special : .virtual
        let resolved = resolveMethod(
            in: site.implOwner, name: site.implName, descriptor: site.implDescriptor, kind: kind)
        switch resolved {
        case .found(let definingClass, let targetMethod):
            noteClass(definingClass)
            if targetMethod.code != nil {
                enqueue(MethodRef(
                    className: definingClass, name: site.implName,
                    descriptor: site.implDescriptor))
            }
        case .external(let extRef):
            recordExternalClass(extRef.className)
        }
        if site.implKind == 5 || site.implKind == 9 {
            var package: Substring?
            if case .found(let owner, let method) = resolved, isPackagePrivate(method) {
                package = packageName(of: owner)
            }
            recordSite(VirtualSite(
                receiverRoot: site.implOwner, name: site.implName,
                descriptor: site.implDescriptor, isInterface: site.implKind == 9, package: package))
        }
    }

    /// Keep the method that a call reaches on an object of this class.
    private func keepTarget(of site: VirtualSite, in className: String) {
        if let package = site.package {
            if let target = hierarchy.packageMethod(
                in: className, package: package, name: site.name, descriptor: site.descriptor),
                target.method.code != nil
            { enqueue(MethodRef(className: target.className, name: site.name, descriptor: site.descriptor)) }
            return
        }
        // A class answers an interface call with whatever its superclass chain
        // provides, even when the superclass does not implement the interface:
        // HashMap$KeyIterator gets Iterator.hasNext from HashMap$HashIterator.
        let kind: InvokeKind =
            site.isInterface && hierarchy.isInterface(className) ? .interface : .virtual
        let resolved = resolveMethod(
            in: className, name: site.name, descriptor: site.descriptor, kind: kind)
        guard case .found(let definingClass, let method) = resolved else { return }
        if method.code != nil {
            let target = MethodRef(className: definingClass, name: site.name, descriptor: site.descriptor)
            enqueue(target)
            if isPlatformClassName(definingClass) {
                result.platformTargets.insert(target)
                // The table has a function that does what a call of it becomes.
                if skipBody?(target, method) == true {
                    noteHookEdges(owner: definingClass, name: site.name, descriptor: site.descriptor)
                }
            }
        } else if method.accessFlags & 0x0100 != 0 {
            noteHookEdges(owner: definingClass, name: site.name, descriptor: site.descriptor)
        }
    }

    func recordSite(_ site: VirtualSite) {
        record(.recordSite(site)) {
        guard knownSites.insert(site).inserted else { return }
        sitesByRoot[site.receiverRoot, default: []].append(site)
        for name in objectsByRoot[site.receiverRoot] ?? [] {
            keepTarget(of: site, in: name)
        }
        }
    }

    /// Whether the program asks classes for their members, until that is seen to.
    var listsMembers = false

    /// Keep what a runtime hook calls behind the bytecode's back.
    func noteHookEdges(caller: String? = nil, owner: String, name: String, descriptor: String) {
        // Non-platform targets have no runtime hooks; this is the common case
        // for application-to-application calls and keeps summaries smaller.
        guard isPlatformClassName(owner) else { return }
        // The tables below name only classes of the JDK. An application class
        // is as good as another, and the effect cannot depend on which it is:
        // it does not get the name. `ReachabilityEffects` relies on this.
        let caller = caller.map { isPlatformClassName($0) ? $0 : applicationCaller }
        record(.noteHookEdges(caller: caller, owner: owner, name: name, descriptor: descriptor)) {
        if owner == "java/lang/Class", memberQueries.contains(name), let caller, asksAnyClassForMembers(caller) {
            listsMembers = true
        }
        guard isPlatformClassName(owner) else { return }
        if owner == "java/lang/Class" && name.hasPrefix("getResource")
            || owner == "jdk/internal/loader/BootLoader" && name.hasPrefix("findResource")
            || owner == serviceLoader && caller != zoneProviders
        { result.findsResources = true }
        if owner == serviceLoader, caller != zoneProviders, !loadsServices {
            loadsServices = true
            serviceProviders = findServiceProviders()
            for name in classOrder { keepProviders(of: name) }
        }
        if owner == fileSystemProvider, name == "loadInstalledProviders" {
            keepProvider(jdkFileSystemProvider)
        }
        if owner == managementFactory, !keepsManagementProvider {
            keepsManagementProvider = true
            keepProvider(managementProvider)
        }
        for provider in providersOfModules(usedBy: owner) where keptModuleProviders.insert(provider).inserted {
            keepProvider(provider)
            if owner == "java/util/random/RandomGeneratorFactory" {
                var hint = ReachabilityHint(type: provider)
                hint.allConstructors = true
                follow(hint)
            }
        }
        if let caller, usesEllipticCurves(caller: caller, owner: owner) {
            if !keepsEllipticCurves {
                keepsEllipticCurves = true
                keepProvider(ellipticCurveProvider)
            }
            if owner.hasPrefix(keyStoreClass), !keepsKeyStores {
                keepsKeyStores = true
                conditional += hintsByCondition.removeValue(forKey: keyStoreUse) ?? []
            }
        }
        if owner.hasPrefix("javax/xml/crypto/"), caller.map({ !isPlatformClassName($0) }) == true, !keepsXMLSignatures {
            keepsXMLSignatures = true
            keepProvider(xmlSignatureProvider)
        }
        if owner == "java/lang/Class", name == "getPackage", !usesPackages {
            usesPackages = true
            for name in classOrder { notePackage(of: name) }
        }
        if owner == "java/lang/Class", name == "getDeclaredClasses", !readsMemberClasses {
            readsMemberClasses = true
            for name in classOrder { noteMemberClasses(of: name) }
        }
        // It asks the superclasses too.
        if owner == "java/lang/Class", name == "getClasses", !readsInheritedClasses {
            readsInheritedClasses = true
            for name in classOrder { noteInheritedClasses(of: name) }
        }
        if owner == "java/lang/Class", name == "getPermittedSubclasses", !readsPermittedClasses {
            readsPermittedClasses = true
            for name in classOrder { notePermittedClasses(of: name) }
        }
        if owner == "java/lang/reflect/Proxy", name == "newProxyInstance" {
            result.makesProxies = true
            // The proxy path wraps undeclared checked exceptions in this
            // class; its Throwable constructor has to be in the image.
            keepExpressionType("java/lang/reflect/UndeclaredThrowableException")
        }
        if owner == "java/lang/Class", name == "getInterfaces", !readsInterfaces {
            readsInterfaces = true
            for name in runtimeClassInterfaces { noteClass(name) }
        }
        if owner == exactCallMethod.className, name == exactCallMethod.name, !callsExactly {
            callsExactly = true
            for name in classOrder { noteDefaultMethods(of: name) }
            for hint in followed { follow(hint) }
        }
        if owner == typeAnnotationParser, !readsTypeAnnotations {
            readsTypeAnnotations = true
            annotated = classOrder
        }
        if owner == "java/lang/Class", name == "getNestMembers", !readsNestMembers {
            readsNestMembers = true
            for name in classOrder { noteNestMembers(of: name) }
        }
        if AnnotationReflection.reads(owner: owner, name: name), !readsAnnotations {
            readsAnnotations = true
            annotated = classOrder
        }
        if caller != nil, GenericReflection.reads(owner: owner, name: name), !result.readsGenerics {
            result.readsGenerics = true
            for ref in GenericReflection.methods { noteCall(ref) }
            signed = classOrder
        }
        // A URL that the JDK makes on its own names a file.
        if let caller, !isPlatformClassName(caller),
            owner == "java/net/URL" && ["<init>", "of"].contains(name) || owner == "java/net/URI" && name == "toURL"
        {
            for handler in urlHandlers { noteCall(handler) }
        }
        if owner == "sun/security/x509/OIDMap", name == "getClass" {
            for constructor in certificateExtensions
            where result.classesOfJDK.insert(constructor.className).inserted { noteCall(constructor) }
        }
        // It makes the public class for names through reflection.
        if caller == "sun/security/x509/X500Name",
            result.classesOfJDK.insert(principalConstructor.className).inserted
        { noteCall(principalConstructor) }
        for isStatic in [false, true] {
            if let added = addedMethod(
                caller: caller ?? "", owner: owner, name: name, descriptor: descriptor, isStatic: isStatic)
            {
                ensureLoaded(added.className)
                let declares = hierarchy.classes[added.className]?.methods.contains {
                    $0.name == added.name && $0.descriptor == added.descriptor
                }
                guard declares == true else { continue }
                noteCall(added)
                noteInitialized(added.className, makesObjects: false)
            }
        }
        let edges = runtimeHookEdges(caller: caller, owner: owner, name: name, descriptor: descriptor)
        for site in edges.sites where externalOwnerSites || hierarchy.isLoaded(site.receiverRoot) {
            recordSite(site)
        }
        for ref in edges.calls { noteCall(ref) }
        }
    }

    /// A static field can be a constant of an interface that a superclass
    /// implements, or that one of those extends.
    func noteConstantOwner(of field: MemberTarget) {
        record(.noteConstantOwner(owner: field.owner, name: field.name, descriptor: field.descriptor)) {
        var names = [field.owner]
        var next = 0
        while next < names.count {
            ensureLoaded(names[next])
            guard let file = hierarchy.classes[names[next]] else { return }
            if file.fields.contains(where: { $0.name == field.name && $0.descriptor == field.descriptor }) {
                if next > 0 { noteInitialized(names[next], makesObjects: false) }
                return
            }
            next += 1
            names += (file.interfaces + [file.superClass].compactMap { $0 }).filter { !names.contains($0) }
        }
        }
    }

    /// The JDK finds a charset by name in a table, which has the names of
    /// classes. Those that `StandardCharsets` has fields for are there anyway.
    var keepsCharsets = false
    var keepsBaseCharsets = false
    var baseCharsetNames: Set<String>?

    /// Keep what a lookup of `name` can find. A constant that `java.base` knows
    /// needs nothing of `jdk.charsets`.
    func keepCharsets(namedBy name: String?) {
        guard let name else { return keepCharsets() }
        if standardCharsetNames.contains(name) { return }
        if namesOfBaseCharsets().contains(name) { keepBaseCharsets() } else { keepCharsets() }
    }

    /// The names that `java.base` of this JDK has, aliases among them.
    func namesOfBaseCharsets() -> Set<String> {
        if let baseCharsetNames { return baseCharsetNames }
        var names = Set<String>()
        for table in ["sun/nio/cs/StandardCharsets$Aliases", "sun/nio/cs/StandardCharsets$Classes"] {
            ensureLoaded(table)
            guard let file = hierarchy.classes[table] else { continue }
            names.formUnion(preHashedKeys(of: file))
        }
        baseCharsetNames = names
        return names
    }

    func keepBaseCharsets() {
        record(.keepBaseCharsets) {
        guard !keepsBaseCharsets else { return }
        keepsBaseCharsets = true
        keepCharsets(namedIn: "sun/nio/cs/StandardCharsets$Classes", package: "sun/nio/cs/")
        result.convertsCharsets = true
        for ref in StringCharsets.methods { noteCall(ref) }
        }
    }

    func keepCharsets() {
        record(.keepCharsets) {
        guard !keepsCharsets else { return }
        keepsCharsets = true
        keepBaseCharsets()
        // The JDK finds this one of `jdk.charsets` as a service.
        let others = "sun/nio/cs/ext/ExtendedCharsets"
        keepCharsets(namedIn: others, package: "sun/nio/cs/ext/")
        var hint = ReachabilityHint(type: others)
        hint.publicConstructors = true
        follow(hint)
        result.findsOtherCharsets = true
        noteCall(StringCharsets.finder)
        }
    }

    /// The names of the classes are among the constants of the table.
    func keepCharsets(namedIn table: String, package: String) {
        ensureLoaded(table)
        guard let file = hierarchy.classes[table] else { return }
        for index in 1 ..< file.pool.count {
            guard case .string(let text)? = try? file.pool.entry(at: index, source: table),
                let name = try? file.pool.utf8(at: text, source: table),
                name.utf8.allSatisfy({ $0 < 128 && $0 != UInt8(ascii: "/") })
            else { continue }
            let type = package + name
            ensureLoaded(type)
            guard hierarchy.isLoaded(type) else { continue }
            var hint = ReachabilityHint(type: type)
            hint.publicConstructors = true
            follow(hint)
        }
    }

    /// `ResourceBundle.getBundle` makes objects of the classes that have the
    /// name it gets, with those of locales after it. It also finds files.
    func followBundles(_ text: Int, at position: Int, in code: CodeAttribute, of classFile: ClassFile) {
        guard code.instructions[(position + 1)...].prefix(8).contains(where: { insn in
                let index: Int
                switch insn.operand {
                case .constantPool(let ix): index = ix
                default: return false
                }
                guard let target = methodTarget(classFile: classFile, index: index, source: classFile.thisClass)
                else { return false }
                if target.owner == "java/util/ResourceBundle" && target.name == "getBundle" { return true }
                if target.owner == "jdk/xml/internal/SecuritySupport" && target.name == "getResourceBundle" {
                    return true
                }
                // The serializer's `Messages(String)` keeps the bundle class name.
                return insn.opcode == .invokespecial && target.name == "<init>"
                    && target.owner.hasSuffix("/Messages")
                    && target.descriptor.hasPrefix("(Ljava/lang/String;)")
            }), let text = try? classFile.pool.utf8(at: text, source: classFile.thisClass),
            !text.isEmpty, !text.hasPrefix("[")
        else { return }
        let base = text.replacingOccurrences(of: ".", with: "/")
        ensureLoaded(base)
        for name in Set(classNames(startingWith: base + "_") + (hierarchy.isLoaded(base) ? [base] : [])).sorted() {
            var hint = ReachabilityHint(type: name)
            hint.publicConstructors = true
            follow(hint)
        }
    }

    /// A class that has the name of one of the JDK as text, in its code or an
    /// annotation, usually looks for that and calls methods of it by
    /// reflection. Their names are in the same class then, as texts or as the
    /// names of its own methods.
    func noteTexts(of name: String) {
        guard let pool = hierarchy.classes[name]?.pool else { return }
        let (types, names) = textsOfNames(in: pool, of: name)
        let makesObjects = names.contains { $0.hasSuffix("newInstance") || $0.hasSuffix("Constructor") }
        for type in types {
            ensureLoaded(type)
            let file = hierarchy.classes[type]
            guard file.map({ $0.accessFlags & 0x0001 != 0 }) ?? classesWithMembers.contains(type) else { continue }
            var hint = ReachabilityHint(type: type)
            hint.methodsArePublic = true
            hint.publicConstructors = makesObjects
            let known = file.map { file in Set(ancestors(of: file.thisClass).flatMap { hierarchy.classes[$0]?.methods.map(\.name) ?? [] }) }
            hint.methods = names.intersection(known ?? names).sorted().map { ReachabilityHint.Method(name: $0, parameters: nil) }
            if file != nil { noteClass(type) }
            if makesObjects || !hint.methods.isEmpty { follow(hint) }
        }
    }

    /// The class that a text constant names. A class of the program can be
    /// made by that name only. One of the JDK counts if the constant is an
    /// argument of `Class.forName`. AspectJ falls back
    /// to its own way to trace if `java.util.logging` cannot be used.
    func classForName(
        _ text: Int, at position: Int, in code: CodeAttribute, of classFile: ClassFile
    ) -> (name: String, isElement: Bool)? {
        guard var text = try? classFile.pool.utf8(at: text, source: classFile.thisClass),
            text != "org.aspectj.weaver.tools.Jdk14TraceFactory"
        else { return nil }
        // The name of an array class needs the class of its elements.
        let isElement = text.hasPrefix("[")
        if isElement {
            let element = text.drop { $0 == "[" }
            guard element.count > 2, element.hasPrefix("L"), element.hasSuffix(";") else { return nil }
            text = String(element.dropFirst().dropLast())
        }
        let name = text.replacingOccurrences(of: ".", with: "/")
        // The program can pass the name on before something looks it up.
        // A framework library often contains class names as plain text, such
        // as security blacklists. Only application code gets this broad
        // lookup; library code must name the class right where it loads it.
        if keepsNamedConstructors, isQualifiedName(text), !isPlatformClassName(name) {
            let fromApplication = namedTextClasses?.contains(classFile.thisClass) ?? true
            let sameInput = isSameArchive(classFile.thisClass, name) ?? false
            if fromApplication || sameInput {
                ensureLoaded(name)
                if hierarchy.isLoaded(name) { return (name, isElement) }
            }
        }
        // `forName(name, initialize, loader)` has the other arguments in between.
        for insn in code.instructions[(position + 1)...].prefix(6) {
            switch (insn.opcode, insn.operand) {
            case (.invokestatic, .constantPool(let index)):
                guard let target = methodTarget(classFile: classFile, index: index, source: classFile.thisClass)
                else { return nil }
                if target.owner == "java/lang/Class", target.name == "forName" { return (name, isElement) }
                guard target.descriptor.hasPrefix("()") else { return nil }
            case (.invokevirtual, .constantPool(let index)):
                guard let target = methodTarget(classFile: classFile, index: index, source: classFile.thisClass)
                else { return nil }
                if target.owner == "java/lang/ClassLoader", target.name == "loadClass",
                    target.descriptor.hasPrefix("(Ljava/lang/String;")
                {
                    return (name, isElement)
                }
                guard target.descriptor == "()Ljava/lang/ClassLoader;" else { return nil }
            case (.ldc, .constantPool(let index)), (.ldcW, .constantPool(let index)):
                guard case .class = try? classFile.pool.entry(at: index, source: classFile.thisClass) else { return nil }
            case (.iconst0, _), (.iconst1, _), (.aconstNull, _), (.aload, _), (.aload0, _), (.aload1, _), (.aload2, _),
                (.aload3, _), (.getstatic, _), (.getfield, _): break
            default: return nil
            }
        }
        return nil
    }

    /// The provider class that a JAXP factory names as the fallback of
    /// `FactoryFinder` (for example
    /// `com.sun.org.apache.xerces.internal.jaxp.DocumentBuilderFactoryImpl`).
    /// The name is a string constant passed to a `FactoryFinder` method, so the
    /// normal reachability scan would never load the provider class; keep the
    /// class, its public constructor and its initializer reachable instead.
    func factoryProviderClass(
        _ text: Int, at position: Int, in code: CodeAttribute, of classFile: ClassFile
    ) -> String? {
        guard let text = try? classFile.pool.utf8(at: text, source: classFile.thisClass),
            text.contains("."), !text.hasPrefix("["), isQualifiedName(text)
        else { return nil }
        let name = text.replacingOccurrences(of: ".", with: "/")
        guard isPlatformClassName(name) else { return nil }
        for insn in code.instructions[(position + 1)...].prefix(6) {
            switch (insn.opcode, insn.operand) {
            case (.invokestatic, .constantPool(let index)):
                guard let target = methodTarget(classFile: classFile, index: index, source: classFile.thisClass)
                else { return nil }
                let isFinder = target.owner.hasSuffix("FactoryFinder")
                    || target.owner == "javax/xml/validation/SchemaFactoryFinder"
                    || target.owner == "javax/xml/xpath/XPathFactoryFinder"
                let isFactory = target.owner.hasPrefix("javax/xml/") && target.name == "newInstance"
                    && target.descriptor.hasPrefix("(Ljava/lang/String;")
                let isSchemaDVFactory = target.owner
                    == "com/sun/org/apache/xerces/internal/impl/dv/SchemaDVFactory"
                    && target.name == "getInstance" && target.descriptor.hasPrefix("(Ljava/lang/String;)")
                let isObjectFactory = target.owner
                    == "com/sun/org/apache/xerces/internal/utils/ObjectFactory"
                    && target.name == "newInstance" && target.descriptor.hasPrefix("(Ljava/lang/String;")
                if (isFinder && ["find", "newInstance", "newFactory", "createInstance"].contains(target.name))
                    || isFactory || isSchemaDVFactory || isObjectFactory {
                    return name
                }
                return nil
            case (.ldc, _), (.ldcW, _), (.iconst0, _), (.iconst1, _), (.aconstNull, _),
                (.aload, _), (.aload0, _), (.aload1, _), (.aload2, _), (.aload3, _),
                (.getstatic, _), (.getfield, _):
                continue
            default:
                return nil
            }
        }
        return nil
    }

    /// Whether the class constant is the argument of a method of the JDK that
    /// initializes a class, or what a field is looked up in: reading a static
    /// one by reflection initializes the class.
    func isInitializedByCall(at position: Int, in code: CodeAttribute, of classFile: ClassFile) -> Bool {
        for insn in code.instructions[(position + 1)...].prefix(2) {
            // The name of the field.
            if [.ldc, .ldcW, .aload, .aload0, .aload1, .aload2, .aload3].contains(insn.opcode) { continue }
            guard case .constantPool(let index) = insn.operand,
                let target = methodTarget(classFile: classFile, index: index, source: classFile.thisClass)
            else { return false }
            return target.name == "ensureClassInitialized" || target.name == "ensureInitialized"
                && target.owner == "java/lang/invoke/MethodHandles$Lookup"
                || target.owner == "java/lang/Class"
                    && ["getDeclaredField", "getField", "getDeclaredFields", "getFields"].contains(target.name)
        }
        return false
    }

    /// See `standardStreamMethods`. Only a class that names `PrintStream` in
    /// a descriptor can have one of the two streams.
    func noteStandardStreams(caller: ClassFile, owner: String, descriptor: String) {
        guard owner == "java/io/OutputStream" || descriptor.contains("Ljava/io/OutputStream;"),
            caller.pool.allEntries(source: caller.thisClass).contains(where: {
                if case .utf8(let text) = $0.entry { return text.contains("Ljava/io/PrintStream;") }
                return false
            })
        else { return }
        record(.noteStandardStreams) { applyStandardStreams() }
    }

    /// A call of a method with a body.
    func noteCall(_ ref: MethodRef) {
        record(.noteCall(ref)) {
        ensureLoaded(ref.className)
        guard case .found(let definingClass, let method) = resolveMethod(
            in: ref.className, name: ref.name, descriptor: ref.descriptor, kind: .special),
            method.code != nil
        else { return }
        if ref.name == "<init>" { noteInitialized(ref.className) }
        // `valueOf` reads the constants.
        if ref.name == "valueOf", hierarchy.classes[definingClass]?.superClass == "java/lang/Enum" {
            noteInitialized(definingClass)
        }
        enqueue(MethodRef(className: definingClass, name: ref.name, descriptor: ref.descriptor))
        }
    }


    func reflectionDependencies() -> ReflectionInferenceDependencies {
        ReflectionInferenceDependencies(
            load: { [unowned self] name in
                self.ensureLoaded(name)
                return self.hierarchy.classes[name]
            },
            resolveMethod: { [unowned self] owner, name, descriptor in
                self.ensureLoaded(owner)
                let kind: InvokeKind = self.hierarchy.isInterface(owner) ? .interface : .virtual
                switch self.resolveMethod(in: owner, name: name, descriptor: descriptor, kind: kind) {
                case .found(let defining, _):
                    return MethodRef(className: defining, name: name, descriptor: descriptor)
                case .external:
                    return nil
                }
            },
            body: { [unowned self] ref in
                self.ensureLoaded(ref.className)
                guard let file = self.hierarchy.classes[ref.className],
                    let method = file.methods.first(where: {
                        $0.name == ref.name && $0.descriptor == ref.descriptor
                    }), method.code != nil
                else { return nil }
                return (file, method)
            },
            ancestors: { [unowned self] in self.ancestors(of: $0) },
            isPlatform: { isPlatformClassName($0) },
            metadataHints: hints.filter { $0.source != nil && !$0.type.isEmpty }
        )
    }

    func springDataRepositoryCall(owner: String, name: String) {
        guard keepsNamedConstructors, !isPlatformClassName(owner),
            rules.conformsToSpringDataRepository(owner)
        else { return }
        record(.springDataRepositoryCall(owner: owner, name: name)) {
            rules.noteSpringDataRepositoryCall(owner: owner, name: name)
        }
    }

    func keepSpringBeanDefinitionFactory(
        target: MemberTarget, insn: Instruction, code: CodeAttribute, classFile: ClassFile
    ) {
        guard rules.isBeanDefinitionFactory(target) else { return }
        record(.springBeanDefinitionFactory(
            owner: target.owner, name: target.name, descriptor: target.descriptor,
            offset: insn.offset, caller: classFile.thisClass)) {
            rules.keepSpringBeanDefinitionFactory(
                target: target, insn: insn, code: code, classFile: classFile)
        }
    }

    func keepReflectionGetMethod(
        target: MemberTarget, insn: Instruction, code: CodeAttribute, classFile: ClassFile
    ) {
        guard rules.isReflectionGetMethod(target) else { return }
        record(.reflectionGetMethod(
            owner: target.owner, name: target.name, descriptor: target.descriptor,
            offset: insn.offset, caller: classFile.thisClass)) {
            rules.keepReflectionGetMethod(
                target: target, insn: insn, code: code, classFile: classFile)
        }
    }

    func keepConstructors(of name: String) {
        record(.keepConstructors(name)) { rules.keepConstructors(of: name) }
    }

    func recordMethodHandle(caller: MethodRef, kind: UInt8, refIndex: Int, classFile: ClassFile) {
        record(.methodHandle(caller: caller, kind: kind, refIndex: refIndex)) {
            recordHandle(
                kind: kind, refIndex: refIndex, classFile: classFile,
                source: caller.className, hierarchy: hierarchy, ensureLoaded: ensureLoaded,
                result: &result, queue: &queue)
        }
    }

    func reflectionInference(_ ref: MethodRef, classFile: ClassFile, method: MethodInfo) {
        record(.reflectionInference(ref)) {
            runReflectionInference(ref, classFile: classFile, method: method)
        }
    }

    private func runReflectionInference(_ ref: MethodRef, classFile: ClassFile, method: MethodInfo) {
        guard inferredMethods.insert(ref).inserted else { return }
        let outcome = ReflectionInference.inspect(
            caller: ref, classFile: classFile, method: method,
            dependencies: reflectionDependencies())
        for (requirement, origins) in outcome.requirements {
            for origin in origins { addReflectionRequirement(requirement, origin) }
        }
        result.unresolvedReflection.formUnion(outcome.unresolved)
        for type in outcome.initialized { noteInitialized(type, makesObjects: false) }
    }

    private func perform(
        _ action: ScanAction, ref: MethodRef, classFile: ClassFile,
        method: MethodInfo, code: CodeAttribute
    ) {
        switch action {
        case .noteClass(let name): noteClass(name)
        case .noteInitialized(let name, let makesObjects): noteInitialized(name, makesObjects: makesObjects)
        case .noteObjects(let name, let evenIfAbstract): noteObjects(of: name, evenIfAbstract: evenIfAbstract)
        case .noteCall(let target): noteCall(target)
        case .enqueue(let target): enqueue(target)
        case .ensureLoaded(let name): ensureLoaded(name)
        case .ensureLoadedWithSuperclasses(let name): ensureLoadedWithSuperclasses(name)
        case .noteHookEdges(let caller, let owner, let name, let descriptor):
            noteHookEdges(caller: caller, owner: owner, name: name, descriptor: descriptor)
        case .recordSite(let site): recordSite(site)
        case .follow(let hint): follow(hint)
        case .noteMemberTypes(let name): noteMemberTypes(of: name)
        case .noteSearchedMethod(let name): noteSearchedMethod(name)
        case .textCall(let owner, let name, let descriptor, let offset):
            noteTextCall(MemberTarget(owner: owner, name: name, descriptor: descriptor), at: offset, in: ref)
        case .passedName(let slot): notePassedName(.argument(slot), in: ref, method)
        case .noteEnumLookup(let target): noteEnumLookup(caller: target)
        case .noteEnumToken(let name): noteEnumToken(name)
        case .noteConstantOwner(let owner, let name, let descriptor):
            noteConstantOwner(of: MemberTarget(owner: owner, name: name, descriptor: descriptor))
        case .deadSkipped(let target): noteDeadSkipped(target)
        case .keepCharsets: keepCharsets()
        case .keepBaseCharsets: keepBaseCharsets()
        case .notePrintStreams: notePrintStreams()
        case .noteStandardStreams: applyStandardStreams()
        case .serviceHint(let hint): applyServiceHint(hint)
        case .insertNamedClass(let name): insertNamedClassValue(name)
        case .insertNamedPlatformInterface(let name): insertNamedPlatformInterfaceValue(name)
        case .insertSetterClass(let name): insertSetterClassValue(name)
        case .recordReflectedExternalMethod(let owner, let name):
            recordReflectedExternalMethodValue(owner, name)
        case .recordExternalClass(let name): recordExternalClassValue(name)
        case .recordDynamicSite(let site): recordDynamicSiteValue(site)
        case .namedByText(let name): namedByTextValue(name)
        case .poolScan(let target): poolScanValue(target)
        case .methodHandle(let caller, let kind, let refIndex):
            let cf: ClassFile?
            if caller == ref { cf = classFile } else { cf = hierarchy.classes[caller.className] }
            if let cf {
                recordHandle(
                    kind: kind, refIndex: refIndex, classFile: cf, source: caller.className,
                    hierarchy: hierarchy, ensureLoaded: ensureLoaded, result: &result, queue: &queue)
            }
        case .springDataRepositoryCall(let owner, let name):
            rules.noteSpringDataRepositoryCall(owner: owner, name: name)
        case .springBeanDefinitionFactory(let owner, let name, let descriptor, let offset, let caller):
            let cf: ClassFile?
            if caller == ref.className { cf = classFile } else { cf = hierarchy.classes[caller] }
            if let cf, let position = code.instructions.firstIndex(where: { $0.offset == offset }) {
                rules.keepSpringBeanDefinitionFactory(
                    target: MemberTarget(owner: owner, name: name, descriptor: descriptor),
                    insn: code.instructions[position], code: code, classFile: cf)
            }
        case .reflectionGetMethod(let owner, let name, let descriptor, let offset, let caller):
            let cf: ClassFile?
            if caller == ref.className { cf = classFile } else { cf = hierarchy.classes[caller] }
            if let cf, let position = code.instructions.firstIndex(where: { $0.offset == offset }) {
                rules.keepReflectionGetMethod(
                    target: MemberTarget(owner: owner, name: name, descriptor: descriptor),
                    insn: code.instructions[position], code: code, classFile: cf)
            }
        case .keepConstructors(let name):
            rules.keepConstructors(of: name)
        case .reflectionInference(let target):
            if target == ref {
                runReflectionInference(target, classFile: classFile, method: method)
            } else if let cf = hierarchy.classes[target.className],
                let targetMethod = cf.methods.first(where: {
                    $0.name == target.name && $0.descriptor == target.descriptor
                })
            {
                runReflectionInference(target, classFile: cf, method: targetMethod)
            }
        }
    }

    func scan(_ ref: MethodRef) {
        let scanStarted = Date()
        defer {
            summaryStore?.scanSeconds += Date().timeIntervalSince(scanStarted)
            summaryStore?.scanCount += 1
        }
        scanned = ref
        guard let classFile = hierarchy.classes[ref.className] else { return }
        guard let method = classFile.methods.first(where: {
            $0.name == ref.name && $0.descriptor == ref.descriptor
        }) else { return }
        guard let code = method.code else { return }
        if let store = summaryStore, let digest = classFile.sourceDigest {
            let variant = summaryVariant(for: ref)
            loadedByScan = []
            if let actions = store.lookup(ref, classDigest: digest, variant: variant, answer: { self.answer($0) }) {
                let replayStarted = Date()
                summaryRecording = nil
                summaryDepth = 0
                for action in actions {
                    perform(action, ref: ref, classFile: classFile, method: method, code: code)
                }
                store.replaySeconds += Date().timeIntervalSince(replayStarted)
                return
            }
            scanRecording(
                ref: ref, classFile: classFile, method: method, code: code, store: store, digest: digest,
                variant: variant)
            return
        }
        summaryRecording = nil
        summaryDepth = 0
        scanLive(ref: ref, classFile: classFile, method: method, code: code)
    }

    /// The actions of each of `refs` as a scan records them, in a session that
    /// has not run. Nil for a method without code.
    func recordedActions(of refs: [MethodRef], usesThreadPool pool: Bool) -> [[ScanAction]?] {
        precondition(!started)
        makeRules()
        usesThreadPool = pool
        return refs.map { ref in
            guard let classFile = hierarchy.classes[ref.className],
                let method = classFile.methods.first(where: {
                    $0.name == ref.name && $0.descriptor == ref.descriptor
                }), let code = method.code
            else { return nil }
            scanned = ref
            usesThreadPool = pool
            rules.forgetMemos()
            summaryRecording = []
            summaryDepth = 0
            scanLive(ref: ref, classFile: classFile, method: method, code: code)
            defer { summaryRecording = nil }
            return summaryRecording
        }
    }

    /// Whether a thread pool is used, which decides how methods are scanned.
    public var scansForThreadPool: Bool { usesThreadPool }

    /// The actions of `needed` that none of `methods` performs, going by the
    /// summaries that `store` has of them. A summary counts if what it read of
    /// the classes still holds.
    func unperformed(
        _ needed: [ScanAction], by methods: [MethodRef], usesThreadPool: Bool, store: ReachabilitySummaryStore
    ) -> (unperformed: [ScanAction], decoded: Int) {
        // A fact has the answer that a search with this store gives.
        summaryStore = store
        var missing = needed
        var decoded = 0
        var next = 0
        while !missing.isEmpty, next < methods.count {
            let batch = methods[next ..< min(next + 4096, methods.count)].compactMap {
                ref -> (ref: MethodRef, digest: String, variants: [String])? in
                guard let digest = hierarchy.classes[ref.className]?.sourceDigest else { return nil }
                let dead = summaryDeadByCaller[ref].map { "|" + $0 } ?? ""
                // A method that was scanned before the pool was used, and that
                // does not name it, has only the summary without it.
                let variants = usesThreadPool ? [summaryVariantPool1, summaryVariantPool0] : [summaryVariantPool0]
                return (ref, digest, variants.map { $0 + dead })
            }
            next += 4096
            decoded += batch.count
            for holder in store.entries(performing: missing, of: batch, usesThreadPool: usesThreadPool)
            where holder.facts.allSatisfy({ answer($0.fact) == $0.answer }) {
                missing.removeAll { holder.performed.contains($0) }
            }
        }
        return (missing, decoded)
    }

    /// The names and types of the methods whose callers give the name of a
    /// method that they look for.
    public var searchedArgumentKeys: Set<String> { Set(nameArguments.keys) }

    /// Scan one caller again with its current hierarchy. Used when a class it
    /// named while missing has since been loaded.
    private func scanForced(_ ref: MethodRef) {
        if scanned == ref { scanned = nil }
        scanned = ref
        guard let classFile = hierarchy.classes[ref.className] else { return }
        guard let method = classFile.methods.first(where: {
            $0.name == ref.name && $0.descriptor == ref.descriptor
        }) else { return }
        guard let code = method.code else { return }
        if let store = summaryStore, let digest = classFile.sourceDigest {
            let variant = summaryVariant(for: ref)
            scanRecording(
                ref: ref, classFile: classFile, method: method, code: code, store: store, digest: digest,
                variant: variant)
            return
        }
        summaryRecording = nil
        summaryDepth = 0
        scanLive(ref: ref, classFile: classFile, method: method, code: code)
    }

    // A read of a class that is not part of a scan's actions has to be added to
    // `ReachabilityEffects`, or a build takes an earlier result that is wrong.
    private func scanLive(
        ref: MethodRef, classFile: ClassFile, method: MethodInfo, code: CodeAttribute
    ) {
        noteHookEdges(owner: ref.className, name: ref.name, descriptor: ref.descriptor)
        if let skipBody, skipBody(ref, method) { return }
        if inferReflection, !isPlatformClassName(ref.className),
            inferenceClasses?.contains(ref.className) != false,
            ReflectionInference.mentionsReflection(classFile, code)
        {
            reflectionInference(ref, classFile: classFile, method: method)
        }
        for hint in providedServices(by: ref, in: classFile, code: code) where hint.condition != nil {
            addServiceHint(hint)
        }
        for (position, insn) in code.instructions.enumerated() {
            if needsPrintStreamClass(insn, in: classFile) { notePrintStreams() }
            if !usesThreadPool, let call = ThreadPoolUse(insn, in: classFile, caller: ref) {
                poolScan(ref)
                if call == .managedBlock {
                    recordSite(VirtualSite(
                        receiverRoot: ThreadPoolUse.blocker, name: "isReleasable", descriptor: "()Z", isInterface: true))
                    recordSite(VirtualSite(
                        receiverRoot: ThreadPoolUse.blocker, name: "block", descriptor: "()Z", isInterface: true))
                }
                continue
            }
            switch (insn.opcode, insn.operand) {
            case (.invokestatic, .constantPool(let index)),
                (.invokespecial, .constantPool(let index)),
                (.invokevirtual, .constantPool(let index)):
                guard let target = methodTarget(classFile: classFile, index: index, source: ref.className) else { continue }
                // A constant-format proof dropped this edge. Do not enqueue
                // the callee or record a virtual site, and do not keep the
                // owner alive solely because of the invoke.
                if deadInvokes.conversion(
                    caller: ref, owner: target.owner, name: target.name,
                    descriptor: target.descriptor) != nil
                {
                    noteDeadSkipped(ref)
                    continue
                }
                // One method makes formats of every kind, and only one of its
                // callers asks for a compact one.
                if ref.className == "java/text/NumberFormat", target.name == compactFormats || ref.name == compactFormats {
                    if ref.name != compactFormats { continue }
                    recordSite(VirtualSite(
                        receiverRoot: "java/text/spi/NumberFormatProvider", name: compactFormats,
                        descriptor: "(Ljava/util/Locale;Ljava/text/NumberFormat$Style;)Ljava/text/NumberFormat;",
                        isInterface: false))
                }
                springDataRepositoryCall(owner: target.owner, name: target.name)
                keepSpringBeanDefinitionFactory(
                    target: target, insn: insn, code: code, classFile: classFile)
                keepReflectionGetMethod(target: target, insn: insn, code: code, classFile: classFile)
                noteTextCall(target, at: insn.offset, in: ref)
                if (target.owner == "org/jboss/logging/Logger" && target.name == "getMessageLogger")
                    || (target.owner == "org/jboss/logging/Messages" && target.name == "getBundle")
                {
                    var types = Set<String>()
                    for previous in code.instructions[..<position].suffix(16) {
                        guard case .constantPool(let poolIndex) = previous.operand,
                            case .class(let nameIndex)? = try? classFile.pool.entry(
                                at: poolIndex, source: classFile.thisClass),
                            let type = try? classFile.pool.utf8(at: nameIndex, source: classFile.thisClass)
                        else { continue }
                        types.insert(type)
                    }
                    for type in types.sorted() {
                        for name in classNames(startingWith: type + "_") where name.contains("$logger") || name.contains("$bundle") {
                            ensureLoaded(name)
                            guard let file = hierarchy.classes[name] else { continue }
                            insertNamedClass(name)
                            noteClass(name)
                            noteMemberTypes(of: name)
                            for method in file.methods where method.name == "<init>" {
                                noteCall(MethodRef(className: name, name: method.name, descriptor: method.descriptor))
                            }
                        }
                    }
                }
                if copiesStackTrace(caller: ref.className, name: target.name) { continue }
                if stopsAt(ref.className, target.owner, (target.name, target.descriptor)) {
                    noteHookEdges(
                        caller: ref.className, owner: target.owner, name: target.name, descriptor: target.descriptor)
                    continue
                }
                if isThreadProbe(caller: ref.className, owner: target.owner, name: target.name) { continue }
                if ref.className == zoneProviders && target.owner == serviceLoader
                    || isLocaleAdapterCall(caller: ref.className, owner: target.owner)
                    || isReplacedMethod(owner: target.owner, name: target.name)
                {
                    noteHookEdges(
                        caller: ref.className, owner: target.owner, name: target.name, descriptor: target.descriptor)
                    continue
                }
                ensureLoadedWithSuperclasses(target.owner)
                noteHookEdges(
                    caller: ref.className,
                    owner: insn.opcode == .invokestatic ? target.owner : hierarchy.threadMethodOwner(
                        target.owner, name: target.name, descriptor: target.descriptor,
                        kind: insn.opcode == .invokespecial ? .special : .virtual),
                    name: target.name, descriptor: target.descriptor)
                noteStandardStreams(caller: classFile, owner: target.owner, descriptor: target.descriptor)
                if makesObjectsOfClasses(owner: target.owner, name: target.name) {
                    for type in classesPassed(byCallAt: insn.offset, in: method, of: classFile) {
                        var hint = ReachabilityHint(type: type)
                        hint.publicConstructors = true
                        follow(hint)
                    }
                }
                if isMemberLookup(owner: target.owner, name: target.name) {
                    if let hint = membersFound(by: insn.offset, in: method, of: classFile) {
                        follow(hint)
                    } else if !isPlatformClassName(ref.className),
                        let passed = methodNameFound(by: insn.offset, in: method, of: classFile)
                    {
                        notePassedName(passed, in: ref, method)
                        if case .constant(let name) = passed {
                            for type in classesNamed(in: code, of: classFile) {
                                ensureLoaded(type)
                                // A class of the runtime is not loaded, and the build looks for its methods.
                                let hasMethod = hierarchy.isLoaded(type)
                                    ? ancestors(of: type).contains { hierarchy.classes[$0]?.methods.contains { $0.name == name } == true }
                                    : isPlatformClassName(type)
                                guard hasMethod else { continue }
                                var hint = ReachabilityHint(type: type)
                                hint.methods = [ReachabilityHint.Method(name: name, parameters: nil)]
                                follow(hint)
                            }
                        }
                    }
                }
                if takesCharsetName(owner: target.owner, name: target.name, descriptor: target.descriptor),
                    !isPlatformClassName(ref.className) || ref.className.hasPrefix("com/sun/")
                {
                    keepCharsets(namedBy: constantCharsetName(byCallAt: insn.offset, in: method, of: classFile))
                }
                if target.owner == "java/lang/reflect/Method", target.name == "getName",
                    !isPlatformClassName(ref.className),
                    let name = comparedMethodName(after: insn.offset, in: code, of: classFile)
                {
                    noteSearchedMethod(name)
                }
                if insn.opcode == .invokestatic && target.owner == "java/lang/Enum" && target.name == "valueOf"
                    || target.owner == "java/lang/Class" && target.name == "getEnumConstants"
                    || target.name == "getEnumConstantsShared"
                {
                    noteEnumLookup(caller: ref)
                }
                let kind: InvokeKind =
                    insn.opcode == .invokestatic ? .static
                    : insn.opcode == .invokespecial ? .special : .virtual
                ensureLoaded(target.owner)
                let resolved = resolveMethod(
                    in: target.owner, name: target.name, descriptor: target.descriptor, kind: kind)
                switch resolved {
                case .found(let definingClass, let targetMethod):
                    // Keep the owner in the closure even when the method is
                    // abstract: codegen still resolves the declaration.
                    noteClass(definingClass)
                    noteClass(target.owner)
                    // A method that the runtime has needs nothing of its class.
                    if kind == .static, staticCallInitializes(definingClass),
                        skipBody?(MethodRef(
                            className: definingClass, name: target.name, descriptor: target.descriptor), targetMethod) != true
                    {
                        noteInitialized(definingClass, makesObjects: false)
                    }
                    // The call throws, because no library is there to have it.
                    if targetMethod.accessFlags & 0x0100 != 0, hasNoNativeLibrary(definingClass) {
                        noteCall(MethodRef(
                            className: "java/lang/UnsatisfiedLinkError", name: "<init>",
                            descriptor: "(Ljava/lang/String;)V"))
                    }
                    // Abstract bodies have no code to enqueue; the recorded
                    // site still discovers overrides, and the vtable holds
                    // a trap for the undispatched case. A virtual call runs
                    // this body only if an object has it, which the site
                    // below finds out.
                    let isVirtual = kind == .virtual && targetMethod.accessFlags & 0x0002 == 0 && externalOwnerSites
                    if targetMethod.code != nil, !isVirtual {
                        enqueue(MethodRef(
                            className: definingClass, name: target.name, descriptor: target.descriptor))
                    }
                case .external(let extRef):
                    recordExternalClass(extRef.className)
                }
                // An unloaded owner (`Object.hashCode` without the JDK) still
                // dispatches to loaded overrides.
                if kind == .virtual, externalOwnerSites || hierarchy.isLoaded(target.owner) {
                    var package: Substring?
                    if case .found(let owner, let method) = resolved, isPackagePrivate(method) {
                        package = packageName(of: owner)
                    }
                    recordSite(VirtualSite(
                        receiverRoot: target.owner, name: target.name,
                        descriptor: target.descriptor, isInterface: false, package: package))
                }
            case (.invokeinterface, .invokeInterface(let index, _)):
                guard let target = methodTarget(classFile: classFile, index: index, source: ref.className) else { continue }
                if deadInvokes.conversion(
                    caller: ref, owner: target.owner, name: target.name,
                    descriptor: target.descriptor) != nil
                {
                    noteDeadSkipped(ref)
                    continue
                }
                springDataRepositoryCall(owner: target.owner, name: target.name)
                noteTextCall(target, at: insn.offset, in: ref)
                noteHookEdges(
                    caller: ref.className, owner: target.owner, name: target.name, descriptor: target.descriptor)
                if stopsAt(ref.className, target.owner, (target.name, target.descriptor)) { continue }
                ensureLoaded(target.owner)
                let resolved = resolveMethod(
                    in: target.owner, name: target.name, descriptor: target.descriptor, kind: .interface)
                switch resolved {
                case .found(let definingClass, let targetMethod):
                    noteClass(definingClass)
                    noteClass(target.owner)
                    if targetMethod.code != nil {
                        enqueue(MethodRef(
                            className: definingClass, name: target.name, descriptor: target.descriptor))
                    }
                case .external(let extRef):
                    recordExternalClass(extRef.className)
                }
                recordSite(VirtualSite(
                    receiverRoot: target.owner, name: target.name,
                    descriptor: target.descriptor, isInterface: true))
            case (.getstatic, .constantPool(let index)),
                (.putstatic, .constantPool(let index)):
                if var field = fieldTarget(classFile: classFile, index: index, source: ref.className), !stopsAt(ref.className, field.owner, nil)
                {
                    if let added = addedFields(owner: field.owner) {
                        ensureLoaded(added)
                        if hierarchy.classes[added]?.fields.contains(where: { $0.name == field.name }) == true {
                            field = MemberTarget(owner: added, name: field.name, descriptor: field.descriptor)
                        }
                    }
                    noteInitialized(field.owner, makesObjects: false)
                    noteConstantOwner(of: field)
                }
            case (.getfield, .constantPool(let index)),
                (.putfield, .constantPool(let index)):
                if let field = fieldTarget(classFile: classFile, index: index, source: ref.className)
                {
                    noteClass(field.owner)
                }
            case (.new_, .constantPool(let index)):
                if let name = classTarget(classFile: classFile, index: index, source: ref.className), !stopsAt(ref.className, name, nil)
                {
                    noteInitialized(name)
                }
            case (.checkcast, .constantPool(let index)),
                (.instanceof, .constantPool(let index)),
                (.anewarray, .constantPool(let index)):
                if let name = classTarget(classFile: classFile, index: index, source: ref.className)
                {
                    noteClass(name)
                }
            case (.multianewarray, .multiArray(let index, _)):
                if let name = classTarget(classFile: classFile, index: index, source: ref.className)
                {
                    noteClass(name)
                }
            case (.ldc, .constantPool(let index)),
                (.ldcW, .constantPool(let index)):
                guard let entry = try? classFile.pool.entry(at: index, source: ref.className) else { continue }
                switch entry {
                case .class(let nameIndex):
                    if let name = try? classFile.pool.utf8(at: nameIndex, source: ref.className) {
                        noteClass(name)
                        noteEnumToken(name)
                        keepConstructors(of: name)
                        // `MBeanServerFactory` makes the default builder with
                        // `Class.newInstance`, so its constructor is reflected.
                        if name == "javax/management/MBeanServerBuilder" {
                            var hint = ReachabilityHint(type: name)
                            hint.publicConstructors = true
                            follow(hint)
                        }
                        // XPath's built-in function table makes each function
                        // class with its public no-arg constructor through
                        // reflection.
                        var keepsPublicConstructor =
                            ref.className == "com/sun/org/apache/xpath/internal/compiler/FunctionTable"
                        // `ObjectPool(Class)` stores a class literal and
                        // calls its public no-arg constructor through
                        // reflection (StringBufferPool and friends).
                        if !keepsPublicConstructor {
                            for next in code.instructions[(position + 1)...].prefix(6) {
                                guard case .constantPool(let ctorIndex) = next.operand,
                                    let target = methodTarget(classFile: classFile, index: ctorIndex, source: ref.className),
                                    target.owner.hasSuffix("/ObjectPool"), target.name == "<init>",
                                    target.descriptor.hasPrefix("(Ljava/lang/Class;")
                                else { continue }
                                keepsPublicConstructor = true
                                break
                            }
                        }
                        if keepsPublicConstructor {
                            let ctor = MethodRef(className: name, name: "<init>", descriptor: "()V")
                            if hierarchy.classes[name]?.methods.contains(where: {
                                $0.name == ctor.name && $0.descriptor == ctor.descriptor && $0.code != nil
                            }) == true {
                                noteCall(ctor)
                            }
                        }
                        if isInitializedByCall(at: position, in: code, of: classFile) {
                            noteInitialized(name, makesObjects: false)
                        }
                    }
                case .string(let text):
                    followBundles(text, at: position, in: code, of: classFile)
                    if let provider = factoryProviderClass(text, at: position, in: code, of: classFile) {
                        ensureLoaded(provider)
                        if hierarchy.isLoaded(provider) {
                            noteClass(provider)
                            noteCall(MethodRef(className: provider, name: "<init>", descriptor: "()V"))
                            noteInitialized(provider)
                            // `FactoryFinder` makes it by reflection lookups,
                            // not only by a direct constructor call.
                            insertNamedClass(provider)
                        }
                    }
                    if let name = try? classFile.pool.utf8(at: text, source: ref.className),
                        ref.className == systemSocketOptions
                            ? name.hasPrefix("jdk.net.")
                            : name.hasPrefix("com.sun.jndi.") && name.hasSuffix("Factory")
                                && !isPlatformClassName(ref.className)
                    {
                        // The JDK makes the options of its system, and the
                        // contexts of JNDI, by the names of the classes.
                        let type = name.replacingOccurrences(of: ".", with: "/")
                        ensureLoaded(type)
                        if hierarchy.isLoaded(type) {
                            var hint = ReachabilityHint(type: type)
                            hint.publicConstructors = true
                            follow(hint)
                        }
                    }
                    let named = classForName(text, at: position, in: code, of: classFile)
                    if let named, named.isElement {
                        // Nothing makes or initializes an element by this.
                        if !isPlatformClassName(classFile.thisClass) { noteClass(named.name) }
                    } else if let name = named?.name {
                        if keepsNamedConstructors {
                            noteClass(name)
                            keepConstructors(of: name)
                        }
                        // They make the tables of a language by their names.
                        if languageTables.contains(ref.className) {
                            var hint = ReachabilityHint(type: name)
                            hint.publicConstructors = true
                            follow(hint)
                        }
                        // It runs the initializer too, if the class is in the program.
                        namedByText(name)
                        // Nothing else may mention it, as for a JDBC driver. The
                        // JDK's own probes for classes that may be absent stay.
                        if !isPlatformClassName(classFile.thisClass) { noteClass(name) }
                    }
                case .methodHandle(let kind, let refIndex):
                    recordMethodHandle(caller: ref, kind: kind, refIndex: refIndex, classFile: classFile)
                default:
                    break
                }
            case (.invokedynamic, .invokeDynamic(let poolIndex)):
                recordDynamicSite(DynamicSite(
                    className: ref.className, methodName: ref.name,
                    descriptor: ref.descriptor, offset: insn.offset))
                if case .site(let site) = parseLambdaMetafactory(
                    classFile: classFile, invokeDynamicIndex: poolIndex)
                {
                    followLambda(site)
                    if keepsNamedConstructors, !isPlatformClassName(ref.className),
                        isPlatformClassName(site.interfaceName)
                    {
                        insertNamedPlatformInterface(site.interfaceName)
                    }
                }
            default:
                break
            }
        }
        // Exception handlers reference their catch types.
        for handler in code.exceptionTable {
            if let catchType = handler.catchType {
                noteClass(catchType)
            }
        }
    
    }

}

/// Transitive closure from roots, fresh. See `ReachabilitySession`.
public func computeReachability(
    entries: [MethodRef], classes: inout [String: ClassFile], includeObjectToString: Bool = true,
    skipBody: ((MethodRef, MethodInfo) -> Bool)? = nil,
    deadInvokes: Set<DeadInvoke> = [],
    loadClass: ClassLoadHook? = nil,
    externalOwnerSites: Bool = true,
    keepsNamedConstructors: Bool = false,
    namedTextClasses: Set<String>? = nil,
    sameArchive: ((String, String) -> Bool)? = nil,
    expressions: ExpressionNames = ExpressionNames(),
    hints: [ReachabilityHint] = [], requirements: ReflectionRequirements = [:],
    inferReflection: Bool = false, inferenceClasses: Set<String>? = nil,
    stopsAt: @escaping (_ caller: String, _ owner: String, _ member: (name: String, descriptor: String)?) -> Bool = {
        _, _, _ in false
    },
    hasRuntimeBody: @escaping (MethodRef) -> Bool = { _ in false },
    findServiceProviders: @escaping () -> [String: [String]] = { [:] },
    findClasses: @escaping (_ prefix: String) -> [String] = { _ in [] }
) -> ReachabilityResult {
    let session = ReachabilitySession(
        entries: entries, classes: classes, includeObjectToString: includeObjectToString,
        skipBody: skipBody, deadInvokes: deadInvokes, loadClass: loadClass,
        externalOwnerSites: externalOwnerSites, keepsNamedConstructors: keepsNamedConstructors,
        namedTextClasses: namedTextClasses, sameArchive: sameArchive, expressions: expressions,
        hints: hints, requirements: requirements, inferReflection: inferReflection,
        inferenceClasses: inferenceClasses,
        stopsAt: stopsAt, hasRuntimeBody: hasRuntimeBody,
        findServiceProviders: findServiceProviders, findClasses: findClasses)
    let result = session.run(deadInvokes: deadInvokes, includeObjectToString: includeObjectToString)!
    classes = session.loadedClasses
    return result
}

/// `ReachabilityHint.includes`, with a name index for a long method list
/// such as the names that searched-method reflection can call.
private func hintIncludes(
    _ hint: ReachabilityHint, _ methodIndex: [String: [ReachabilityHint.Method]]?,
    _ method: MethodInfo, inherited: Bool
) -> Bool {
    guard let methodIndex else { return hint.includes(method, inherited: inherited) }
    let isPublic = method.accessFlags & 0x0001 != 0
    if method.name == "<init>" {
        if !inherited, hint.allConstructors || hint.publicConstructors && isPublic { return true }
    } else if method.name == "<clinit>" {
        return false
    } else if hint.publicMethods && isPublic || hint.allMethods && !inherited {
        return true
    }
    guard !inherited || method.name != "<init>" else { return false }
    guard let candidates = methodIndex[method.name] else { return false }
    for candidate in candidates
    where candidate.parameters.map(method.descriptor.hasPrefix) != false {
        return true
    }
    return false
}

/// The classes that a method descriptor names.
private func signatureClasses(of descriptor: String) -> [String] {
    descriptor.split(separator: ";").compactMap { part in
        part.firstIndex(of: "L").map { String(part[part.index(after: $0)...]) }
    }
}

/// The interfaces of the JDK that a dynamic proxy for one of `names` can have.
/// Its handler gets their methods, and usually calls them on the object behind
/// the proxy. `Object` counts, for `toString`, `equals` and `hashCode`. The
/// object can also be what one of `makers` returns, as a `@Bean` method does.
private func proxiedPlatformInterfaces(
    of names: Set<String>, making makers: [MethodRef], in reachability: ReachabilityResult, classes: [String: ClassFile]
) -> Set<String> {
    var result: Set<String> = ["java/lang/Object"]
    var seen = Set<String>()
    var pending = Array(names.union(reachability.namedPlatformInterfaces))
    for maker in makers {
        pending += signatureClasses(of: String(maker.descriptor.drop { $0 != ")" }))
    }
    while let name = pending.popLast() {
        guard seen.insert(name).inserted, let file = classes[name] else { continue }
        if file.accessFlags & 0x2200 == 0x0200, isPlatformClassName(name), reachability.classes.contains(name) {
            result.insert(name)
        }
        pending += file.interfaces + [file.superClass].compactMap { $0 }
    }
    return result
}

/// Whether a static call initializes its owner. Admitted JDK initializers
/// set up VM state (`Unsafe` array scales, CDS) that the runtime provides
/// as hooks, so a JDK class initializes at its first `new` or static field
/// access instead; application classes follow JVMS §5.5.
public func staticCallInitializes(_ className: String) -> Bool {
    true
}

/// The method behind a call of `JavaUtilCollectionAccess`, with which other
/// packages make unmodifiable lists of arrays that they no longer change.
public func trustedListFactory(owner: String, name: String, descriptor: String) -> MethodRef? {
    guard owner == "jdk/internal/access/JavaUtilCollectionAccess", name.hasPrefix("listFromTrustedArray") else { return nil }
    return MethodRef(className: "java/util/ImmutableCollections", name: name, descriptor: descriptor)
}

/// Methods a runtime hook calls itself. The bytecode names only the hook,
/// so the vtable dispatches and the direct calls behind it need edges here.
private struct HookEdges {
    var sites: [VirtualSite] = []
    var calls: [MethodRef] = []

    mutating func interface(_ root: String, _ name: String, _ descriptor: String) {
        sites.append(VirtualSite(
            receiverRoot: root, name: name, descriptor: descriptor, isInterface: true))
    }

    mutating func object(_ name: String, _ descriptor: String) {
        sites.append(VirtualSite(
            receiverRoot: "java/lang/Object", name: name, descriptor: descriptor,
            isInterface: false))
    }
}

/// Make a stream out of `System.out` or `System.err`, for a call that takes
/// an `OutputStream`.
public let standardStreamMethods = [
    MethodRef(className: "java/io/FileDescriptor", name: "<init>", descriptor: "(I)V"),
    MethodRef(className: "java/io/FileOutputStream", name: "<init>", descriptor: "(Ljava/io/FileDescriptor;)V"),
]

/// The JDK gives an exception the stack trace of another. The runtime does so
/// without making the trace.
public func copiesStackTrace(caller: String, name: String) -> Bool {
    caller == "sun/nio/ch/NioSocketImpl" && ["getStackTrace", "setStackTrace"].contains(name)
}

public let privilegedExceptionAction = "java/security/PrivilegedExceptionAction"

/// Whether this class of the JDK, or the one it is nested in, only unwraps the
/// exceptions that `AccessController` wraps, so that they can pass as they are.
/// `URLClassLoader` unwraps them itself.
public func runsPrivilegedActions(_ name: String) -> Bool {
    (name.hasPrefix("java/net/") || name.hasPrefix("sun/net/") || name.hasPrefix(serviceLoader)
        || name == "sun/security/x509/X500Name") && !name.hasPrefix("java/net/URLClassLoader")
}

/// The JDK finds the handlers of these protocols by the names of their
/// classes. The order is that of `spacebound_url_protocol`.
public let urlHandlers = ["http", "https", "mailto", "jmod"].map {
    MethodRef(className: "sun/net/www/protocol/\($0)/Handler", name: "<init>", descriptor: "()V")
}

private let principalConstructor = MethodRef(
    className: "javax/security/auth/x500/X500Principal", name: "<init>",
    descriptor: "(Lsun/security/x509/X500Name;)V")

/// The JDK makes these objects by reflection, when it reads a certificate.
let certificateExtensions = [
    "AuthorityInfoAccess", "AuthorityKeyIdentifier", "BasicConstraints", "CRLDistributionPoints",
    "CertificatePolicies", "ExtendedKeyUsage", "FreshestCRL", "InhibitAnyPolicy", "IssuerAlternativeName", "KeyUsage",
    "NameConstraints", "NetscapeCertType", "OCSPNoCheck", "PolicyConstraints", "PolicyMappings", "PrivateKeyUsage",
    "SubjectAlternativeName", "SubjectInfoAccess", "SubjectKeyIdentifier",
].map {
    MethodRef(
        className: "sun/security/x509/\($0)Extension", name: "<init>",
        descriptor: "(Ljava/lang/Boolean;Ljava/lang/Object;)V")
}

/// How the runtime makes and reads addresses, for the native methods of the
/// network classes.
public let addressMethods = [
    MethodRef(
        className: "java/net/InetAddress", name: "getByAddress",
        descriptor: "(Ljava/lang/String;[B)Ljava/net/InetAddress;"),
    MethodRef(className: "java/net/Inet4Address", name: "getAddress", descriptor: "()[B"),
    MethodRef(className: "java/net/Inet6Address", name: "getAddress", descriptor: "()[B"),
    MethodRef(className: "java/net/Inet6Address", name: "getScopeId", descriptor: "()I"),
]

/// Classes that `conf/logging.properties` of the JDK names. `LogManager` makes
/// objects of them by reflection.
let logManagerObjects = ["java/util/logging/ConsoleHandler", "java/util/logging/SimpleFormatter"]

/// Names the other end of an accepted connection.
public let socketAddressConstructor = MethodRef(
    className: "java/net/InetSocketAddress", name: "<init>", descriptor: "(Ljava/net/InetAddress;I)V")

public let printStreamClass = "java/io/PrintStream"

/// The runtime prints to `System.out` and `System.err` itself. The JDK's class
/// is part of a program that makes a `PrintStream`, or calls a method that the
/// runtime does not have. See `emitPrintStreamCall`.
func needsPrintStreamClass(_ insn: Instruction, in classFile: ClassFile) -> Bool {
    guard case .constantPool(let index) = insn.operand else { return false }
    switch insn.opcode {
    case .new_: return classTarget(classFile: classFile, index: index, source: classFile.thisClass) == printStreamClass
    case .invokevirtual:
        guard let target = methodTarget(classFile: classFile, index: index, source: classFile.thisClass),
            target.owner == printStreamClass
        else { return false }
        // The JDK's classes print plain text too, which the runtime's streams
        // can. Only the JDK's class formats: from JDK 25 on, `TimeZone` warns
        // with `System.err.printf`.
        if ["printf", "format"].contains(target.name) { return true }
        return !isPlatformClassName(classFile.thisClass) && !["println", "print", "flush"].contains(target.name)
    case .invokestatic:
        guard let target = methodTarget(classFile: classFile, index: index, source: classFile.thisClass) else { return false }
        return target.owner == "java/lang/System" && ["setOut", "setErr"].contains(target.name)
    default: return false
    }
}

/// Makes a `PrintStream` for `System.out` or `System.err`.
public let printStreamMethods = standardStreamMethods + [
    MethodRef(className: printStreamClass, name: "<init>", descriptor: "(Ljava/io/OutputStream;Z)V")
]

/// What `Throwable.printStackTrace` calls on the `PrintWriter` it is given.
public let stackTraceWriterMethod = MethodRef(
    className: "java/io/PrintWriter", name: "println", descriptor: "(Ljava/lang/String;)V")

/// The methods behind `System.getProperties()` and `System.getenv()`, which
/// make objects of loaded classes.
public func systemMapMethods(isEnvironment: Bool) -> [MethodRef] {
    let object = "Ljava/lang/Object;"
    let text = "Ljava/lang/String;"
    if isEnvironment {
        return [
            MethodRef(className: "java/util/HashMap", name: "<init>", descriptor: "()V"),
            MethodRef(className: "java/util/HashMap", name: "put", descriptor: "(\(object)\(object))\(object)"),
            MethodRef(
                className: "java/util/Collections", name: "unmodifiableMap",
                descriptor: "(Ljava/util/Map;)Ljava/util/Map;"),
        ]
    }
    let properties = "java/util/Properties"
    return [
        MethodRef(className: properties, name: "<init>", descriptor: "()V"),
        MethodRef(className: properties, name: "getProperty", descriptor: "(\(text))\(text)"),
        MethodRef(className: properties, name: "setProperty", descriptor: "(\(text)\(text))\(object)"),
        MethodRef(className: properties, name: "remove", descriptor: "(\(object))\(object)"),
    ]
}

/// An object that stands in for the result of a call, because the call needs
/// class loading.
public struct MadeObject: Sendable {
    /// Its constructor, or a static method that returns it.
    public let method: MethodRef
    /// The runtime function that makes the first argument. Others are null.
    public let argument: String?
    /// A runtime function that gets the last argument of the call first.
    public var check: String?
    /// If not empty, the last of these fields and the last argument of the call
    /// are the arguments. The first is one of the receiver, the next one of the
    /// object in it, and so on.
    public var firstFields: [(owner: String, field: String)] = []
    /// `argument` gets the receiver of the call.
    public var describesReceiver = false
    /// All arguments, as they stand in the call. The last argument of the
    /// replaced call takes the place of nil.
    public var passed: [String?]?
}

public func madeObject(caller: String, owner: String, name: String) -> MadeObject? {
    switch (caller, owner, name) {
    // The JVM makes this group with a private constructor.
    case (_, "java/lang/ThreadMethods", "systemGroup"):
        return MadeObject(
            method: MethodRef(className: "java/lang/ThreadGroup", name: "<init>", descriptor: "()V"), argument: nil)
    // A resource, which the image holds as a file.
    case ("java/util/Currency$1", "java/lang/Class", "getResourceAsStream"),
        ("java/util/Currency", "java/lang/Class", "getResourceAsStream"):
        return MadeObject(
            method: MethodRef(
                className: "java/io/FileInputStream", name: "<init>", descriptor: "(Ljava/lang/String;)V"),
            argument: "spacebound_jdk_currency_path")
    // Only the Julian calendar gets here.
    case ("sun/util/calendar/CalendarSystem", "java/lang/Class", "newInstance"):
        return MadeObject(
            method: MethodRef(className: "sun/util/calendar/JulianCalendar", name: "<init>", descriptor: "()V"),
            argument: nil)
    case ("java/net/ProxySelector", "java/lang/Class", "newInstance"):
        return MadeObject(
            method: MethodRef(className: "sun/net/spi/DefaultProxySelector", name: "<init>", descriptor: "()V"),
            argument: nil)
    case ("java/time/zone/ZoneRulesProvider", "java/util/ServiceLoader", "iterator"):
        return MadeObject(
            method: MethodRef(
                className: "java/util/Collections", name: "emptyIterator", descriptor: "()Ljava/util/Iterator;"),
            argument: nil)
    // The providers in modules of the JDK.
    case (_, moduleProviderIterator, "iteratorFor"):
        return MadeObject(
            method: MethodRef(
                className: "java/util/ServiceLoaderMethods", name: "providers",
                descriptor: "(Ljava/lang/Class;Ljava/lang/ClassLoader;)Ljava/util/Iterator;"),
            argument: nil,
            firstFields: [
                (moduleProviderIterator, "this$0:Ljava/util/ServiceLoader;"), (serviceLoader, "service:Ljava/lang/Class;"),
            ])
    // The providers in an explicit module layer; none are in the image.
    case (_, "java/util/ServiceLoader$LayerLookupIterator", "providers"):
        return MadeObject(
            method: MethodRef(
                className: "java/util/Collections", name: "emptyIterator", descriptor: "()Ljava/util/Iterator;"),
            argument: nil)
    // The type and the languages of a provider, which only its lists need.
    case ("java/text/DecimalFormatSymbols", _, "getDecimalFormatSymbolsProvider"):
        return MadeObject(
            method: MethodRef(
                className: "sun/util/locale/provider/DecimalFormatSymbolsProviderImpl", name: "<init>",
                descriptor: "(Lsun/util/locale/provider/LocaleProviderAdapter$Type;Ljava/util/Set;)V"),
            argument: nil)
    case ("java/text/NumberFormat", _, "getNumberFormatProvider"):
        return MadeObject(
            method: MethodRef(
                className: "sun/util/locale/provider/NumberFormatProviderImpl", name: "<init>",
                descriptor: "(Lsun/util/locale/provider/LocaleProviderAdapter$Type;Ljava/util/Set;)V"),
            argument: nil)
    // The modules that the runtime knows by name.
    case (_, "java/lang/module/ModuleFinder", "findAll"), (_, "java/lang/module/Configuration", "modules"):
        return MadeObject(
            method: MethodRef(
                className: "java/util/Set", name: "of", descriptor: "([Ljava/lang/Object;)Ljava/util/Set;"),
            argument: "spacebound_module_parts", describesReceiver: true)
    // A worker without a security manager; see `isWorkerWithPermissions`.
    case (_, "java/util/concurrent/ForkJoinPool$DefaultForkJoinWorkerThreadFactory", "newRegularWithACC"),
        (_, "java/util/concurrent/ForkJoinPool$DefaultForkJoinWorkerThreadFactory", "newCommonWithACC"):
        return MadeObject(
            method: MethodRef(
                className: "java/util/concurrent/ForkJoinWorkerThread", name: "<init>",
                descriptor: "(Ljava/lang/ThreadGroup;Ljava/util/concurrent/ForkJoinPool;ZZ)V"),
            argument: nil, passed: ["ptr null", nil, "i32 1", "i32 0"])
    case (_, "java/lang/Thread", "getState"):
        return MadeObject(
            method: MethodRef(
                className: "java/lang/Thread$State", name: "valueOf",
                descriptor: "(Ljava/lang/String;)Ljava/lang/Thread$State;"),
            argument: "spacebound_thread_state", describesReceiver: true)
    default: return nil
    }
}

private let compactFormats = "getCompactNumberInstance"

/// Classes of Spacebound that make the JDK's tables of texts in a language.
private let languageTables: Set<String> = [
    "sun/util/resources/LocaleData", "sun/util/resources/LocaleNameTexts", "sun/util/resources/CurrencyNameTexts",
]

private let systemSocketOptions = "jdk/net/ExtendedSocketOptions$PlatformSocketOptions"

public let serviceLoader = "java/util/ServiceLoader"
/// The file system of a zip file comes from a module, as a service. See
/// `spacebound_service_module_provider`.
private let fileSystemProvider = "java/nio/file/spi/FileSystemProvider"
private let jdkFileSystemProvider = "jdk/nio/zipfs/ZipFileSystemProvider"

public let moduleProviderIterator = "java/util/ServiceLoader$ModuleServicesLookupIterator"

/// Looks for further rules of time zones. There are none; see `madeObject`.
private let zoneProviders = "java/time/zone/ZoneRulesProvider"

/// Calls that look for a file of the inputs. The boot loader answers for all
/// of them.
public enum ResourceLookup: Sendable {
    case url, allURLs, classURL, classStream

    public init?(caller: String, owner: String, name: String) {
        switch (caller, owner, name) {
        // Finds the JDK's own file; see `madeObject`.
        case ("java/util/Currency$1", _, _), ("java/util/Currency", _, _): return nil
        case ("java/lang/ClassLoader", "jdk/internal/loader/BootLoader", "findResource"): self = .url
        case ("java/lang/ClassLoader", "jdk/internal/loader/BootLoader", "findResources"): self = .allURLs
        case (_, "java/lang/Class", "getResource"): self = .classURL
        case (_, "java/lang/Class", "getResourceAsStream"): self = .classStream
        default: return nil
        }
    }

    public static let urlConstructor = MethodRef(
        className: "java/net/URL", name: "<init>", descriptor: "(Ljava/lang/String;)V")
    public static let streamConstructor = MethodRef(
        className: "java/io/FileInputStream", name: "<init>", descriptor: "(Ljava/lang/String;)V")
    public static let listConstructor = MethodRef(className: "java/util/Vector", name: "<init>", descriptor: "()V")
    public static let listSize = MethodRef(className: "java/util/Vector", name: "size", descriptor: "()I")
    public static let listAdd = MethodRef(
        className: "java/util/Vector", name: "addElement", descriptor: "(Ljava/lang/Object;)V")
    public static let listElements = MethodRef(
        className: "java/util/Vector", name: "elements", descriptor: "()Ljava/util/Enumeration;")

    /// The methods of the JDK that the call runs.
    var calls: [MethodRef] {
        switch self {
        case .url, .classURL: return [Self.urlConstructor]
        case .classStream: return [Self.streamConstructor]
        case .allURLs:
            return [Self.urlConstructor, Self.listConstructor, Self.listSize, Self.listAdd, Self.listElements]
        }
    }
}

private let charSequenceDescriptorBytes = Array("Ljava/lang/CharSequence;".utf8)

private func fastUTF8Contains(_ text: String, _ pattern: [UInt8]) -> Bool {
    guard !pattern.isEmpty, text.utf8.count >= pattern.count else { return false }
    var text = text
    return text.withUTF8 { hay in
        let limit = hay.count - pattern.count
        let first = pattern[0]
        var i = 0
        while i <= limit {
            if hay[i] == first {
                var j = 1
                while j < pattern.count && hay[i + j] == pattern[j] { j += 1 }
                if j == pattern.count { return true }
            }
            i += 1
        }
        return false
    }
}

private func runtimeHookEdges(caller: String?, owner: String, name: String, descriptor: String) -> HookEdges {
    var edges = HookEdges()
    // The runtime reads a CharSequence that a class defines as its text.
    if owner.hasPrefix("java/"), fastUTF8Contains(descriptor, charSequenceDescriptorBytes) {
        edges.interface("java/lang/CharSequence", "toString", "()Ljava/lang/String;")
    }
    if let factory = trustedListFactory(owner: owner, name: name, descriptor: descriptor) { edges.calls.append(factory) }
    if let caller, let made = madeObject(caller: caller, owner: owner, name: name) { edges.calls.append(made.method) }
    if let caller, let lookup = ResourceLookup(caller: caller, owner: owner, name: name) { edges.calls += lookup.calls }
    switch (owner, name) {
    case ("java/lang/ref/ReferenceQueue", "poll"), ("java/lang/ref/ReferenceQueue", "remove"),
        ("java/lang/ref/Reference", "isEnqueued"):
        edges.calls.append(referenceHandler(for: name))
    case ("java/lang/invoke/MethodHandle", "invokeExact"), ("java/lang/invoke/MethodHandle", "invoke"):
        edges.calls.append(methodHandleLink)
    case ("sun/nio/fs/UnixNativeDispatcher", _), ("sun/nio/fs/BsdNativeDispatcher", _), ("sun/nio/fs/LinuxWatchService", _):
        // For a system call that fails.
        edges.calls.append(MethodRef(
            className: "sun/nio/fs/UnixException", name: "<init>", descriptor: "(I)V"))
    case ("java/lang/reflect/AccessibleObject", "setAccessible"), ("java/lang/reflect/Field", "setAccessible"),
        ("java/lang/reflect/Method", "setAccessible"), ("java/lang/reflect/Constructor", "setAccessible"):
        // For a member of a package that its module does not open.
        if caller.map(isPlatformClassName) != true {
            edges.calls.append(MethodRef(
                className: "java/lang/reflect/InaccessibleObjectException", name: "<init>",
                descriptor: "(Ljava/lang/String;)V"))
        }
    case ("java/lang/invoke/MethodHandles", "byteBufferViewVarHandle"):
        edges.calls.append(MethodRef(
            className: "java/nio/ReadOnlyBufferException", name: "<init>", descriptor: "()V"))
    case ("java/net/InetAddress", "isIPv6Supported"): edges.calls += addressMethods
    case ("sun/nio/ch/Net", "accept"): edges.calls.append(socketAddressConstructor)
    case ("sun/nio/ch/DatagramChannelImpl", "receive0"), ("sun/nio/ch/DatagramChannelImpl", "send0"),
        ("sun/nio/ch/DatagramDispatcher", _):
        // For a connected channel whose other end does not listen.
        edges.calls.append(MethodRef(
            className: "java/net/PortUnreachableException", name: "<init>", descriptor: "()V"))
    case ("java/util/zip/Inflater", _) where name.hasPrefix("inflateB"):
        // For data that is not compressed.
        edges.calls.append(MethodRef(
            className: "java/util/zip/DataFormatException", name: "<init>", descriptor: "(Ljava/lang/String;)V"))
    case ("java/lang/InheritableThreadLocal", "createMap"):
        // New threads then copy the map.
        edges.calls.append(MethodRef(
            className: "java/lang/ThreadLocal", name: "createInheritedMap",
            descriptor: "(Ljava/lang/ThreadLocal$ThreadLocalMap;)Ljava/lang/ThreadLocal$ThreadLocalMap;"))
    case ("java/lang/String", "format"), ("java/lang/String", "formatted"):
        let format = descriptor.hasPrefix("(Ljava/util/Locale;")
            ? "(Ljava/util/Locale;Ljava/lang/String;[Ljava/lang/Object;)Ljava/util/Formatter;"
            : "(Ljava/lang/String;[Ljava/lang/Object;)Ljava/util/Formatter;"
        for (name, descriptor) in [("<init>", "()V"), ("format", format), ("toString", "()Ljava/lang/String;")] {
            edges.calls.append(MethodRef(
                className: "java/util/Formatter", name: name, descriptor: descriptor))
        }
    case ("java/lang/Class", "forName") where descriptor.contains("Ljava/lang/ClassLoader;"):
        edges.sites.append(VirtualSite(
            receiverRoot: "java/lang/ClassLoader", name: "loadClass",
            descriptor: "(Ljava/lang/String;)Ljava/lang/Class;", isInterface: false))
    case ("java/security/AccessController", "doPrivileged"):
        // See `runsPrivilegedActions` for the other kind of action.
        edges.interface("java/security/PrivilegedAction", "run", "()Ljava/lang/Object;")
    case ("java/lang/System", "getProperties"), ("java/lang/System", "getenv"):
        if descriptor.hasPrefix("()") { edges.calls += systemMapMethods(isEnvironment: name == "getenv") }
    case (_, "printStackTrace") where descriptor == "(Ljava/io/PrintWriter;)V":
        let println = stackTraceWriterMethod
        edges.calls.append(println)
        edges.sites.append(VirtualSite(
            receiverRoot: println.className, name: println.name, descriptor: println.descriptor,
            isInterface: false))
    case (_, "printStackTrace") where ["()V", "(Ljava/io/PrintStream;)V"].contains(descriptor):
        edges.sites.append(VirtualSite(
            receiverRoot: printStreamClass, name: "println", descriptor: "(Ljava/lang/String;)V", isInterface: false))
    case (threadOwner, "setUncaughtExceptionHandler"), (threadOwner, "setDefaultUncaughtExceptionHandler"),
        (_, "systemGroup") where owner == threadOwner || owner == "java/lang/ThreadMethods":
        edges.interface(
            "java/lang/Thread$UncaughtExceptionHandler", "uncaughtException",
            "(Ljava/lang/Thread;Ljava/lang/Throwable;)V")
    case ("java/lang/RuntimeMethods", "addHook"):
        edges.object("run", "()V")
    // The constructor of every class that extends Thread calls it.
    case ("java/lang/Thread", "<init>"):
        edges.object("run", "()V")
    case ("java/util/Objects", "equals")
    where descriptor == "(Ljava/lang/Object;Ljava/lang/Object;)Z":
        edges.object("equals", "(Ljava/lang/Object;)Z")
    default:
        break
    }
    return edges
}

/// Superclass chain (by name, crossing into unloaded supers like
/// `java/lang/Object`) plus transitive loaded interfaces.
private func ancestors(of name: String, in hierarchy: ClassHierarchy) -> [String] {
    var out = [name]
    var current: String? = name
    while let cls = current, hierarchy.isLoaded(cls) {
        if let superName = hierarchy.superclassName(of: cls) {
            out.append(superName)
            current = superName
        } else {
            break
        }
    }
    out += hierarchy.orderedInterfaces(of: name)
    return out
}

struct MemberTarget {
    let owner: String
    let name: String
    let descriptor: String
}

func methodTarget(classFile: ClassFile, index: Int, source: String) -> MemberTarget? {
    guard let entry = try? classFile.pool.entry(at: index, source: source) else { return nil }
    switch entry {
    case .methodref(let owner, let nat), .interfaceMethodref(let owner, let nat):
        guard let ownerName = try? classFile.pool.className(at: owner, source: source),
            let (name, descriptor) = try? classFile.pool.nameAndType(at: nat, source: source)
        else { return nil }
        return MemberTarget(owner: ownerName, name: name, descriptor: descriptor)
    default:
        return nil
    }
}

private func fieldTarget(classFile: ClassFile, index: Int, source: String) -> MemberTarget? {
    guard let entry = try? classFile.pool.entry(at: index, source: source) else { return nil }
    guard case .fieldref(let owner, let nat) = entry,
        let ownerName = try? classFile.pool.className(at: owner, source: source),
        let (name, descriptor) = try? classFile.pool.nameAndType(at: nat, source: source)
    else { return nil }
    return MemberTarget(owner: ownerName, name: name, descriptor: descriptor)
}

private func classTarget(classFile: ClassFile, index: Int, source: String) -> String? {
    guard let entry = try? classFile.pool.entry(at: index, source: source),
        case .class(let nameIndex) = entry,
        let name = try? classFile.pool.utf8(at: nameIndex, source: source)
    else { return nil }
    // Array descriptors (`[Ljava/lang/String;`) name their element class.
    if name.first == "[", let parsed = try? parseFieldDescriptor(name) {
        switch parsed {
        case .object(let element): return element
        case .array(let element, _):
            if case .object(let name) = element { return name }
            return "java/lang/Object"
        default: return "java/lang/Object"
        }
    }
    return name
}

private func recordHandle(
    kind: UInt8, refIndex: Int, classFile: ClassFile, source: String,
    hierarchy: ClassHierarchy, ensureLoaded: (String) -> Void,
    result: inout ReachabilityResult, queue: inout [MethodRef]
) {
    guard let entry = try? classFile.pool.entry(at: refIndex, source: source) else { return }
    let target: MemberTarget?
    let invokeKind: InvokeKind
    switch (kind, entry) {
    case (5, .methodref(let owner, let nat)),
        (6, .methodref(let owner, let nat)),
        (7, .methodref(let owner, let nat)),
        (9, .interfaceMethodref(let owner, let nat)),
        (8, .methodref(let owner, let nat)):
        guard let ownerName = try? classFile.pool.className(at: owner, source: source),
            let (name, descriptor) = try? classFile.pool.nameAndType(at: nat, source: source)
        else { return }
        ensureLoaded(ownerName)
        target = MemberTarget(owner: ownerName, name: name, descriptor: descriptor)
        invokeKind =
            kind == 5 ? .virtual : kind == 9 ? .interface
            : (kind == 7 || kind == 8) ? .special : .static
    default:
        return
    }
    guard let target else { return }
    let resolved = hierarchy.method(
        in: target.owner, name: target.name, descriptor: target.descriptor, kind: invokeKind)
    switch resolved {
    case .found(let definingClass, _):
        let ref = MethodRef(className: definingClass, name: target.name, descriptor: target.descriptor)
        if !result.methods.contains(ref) {
            result.methods.insert(ref)
            queue.append(ref)
        }
    case .external(let extRef):
        result.externalClasses.insert(extRef.className)
    }
}

/// Whether a text looks like `shop.cart.Item` and is worth a look for a class.
func isQualifiedName(_ text: String) -> Bool {
    text.utf8.contains(UInt8(ascii: ".")) && !text.hasPrefix(".") && !text.hasSuffix(".")
        && text.unicodeScalars.allSatisfy { $0 == "." || $0 == "_" || $0 == "$" || $0.properties.isAlphabetic || $0.properties.numericType != nil }
}

/// A call that passes a text. See `noteTextCall`.
struct TextCall {
    let owner: String
    let caller: MethodRef
    let offset: Int
}

/// Stands for any class of the application as the caller in a recorded action.
let applicationCaller = "<application>"

/// The texts of a class that `noteTexts` goes by: the names of types of the
/// JDK, and what can be the name of a method.
func textsOfNames(in pool: ConstantPool, of name: String) -> (types: [String], names: Set<String>) {
    var types: [String] = []
    var names = Set<String>()
    for index in 1 ..< pool.count {
        guard case .utf8(let text)? = try? pool.entry(at: index, source: name) else { continue }
        if text.hasPrefix("java."), isQualifiedName(text) {
            types.append(text.replacingOccurrences(of: ".", with: "/"))
        } else if text.utf8.allSatisfy({ $0 >= 0x80 || $0 == 0x5F || $0 >= 0x30 && $0 < 0x3A || $0 | 0x20 >= 0x61 && $0 | 0x20 <= 0x7A }) {
            names.insert(text)
        }
    }
    return (types, names)
}
