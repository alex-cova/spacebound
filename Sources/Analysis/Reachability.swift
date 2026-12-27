import ClassFile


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
public struct ReachabilityResult: Sendable {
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
    public var reflectedExternalMethods: [String: Set<String>] = [:]
}

/// A recorded virtual/interface call site needing override checks.
private struct VirtualSite: Hashable {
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

/// Thymeleaf builds these expression objects and delegates from template
/// expression names, and Spring EL invokes their public methods by reflection.
private let thymeleafExpressionClasses: Set<String> = [
    "org/thymeleaf/spring6/expression/Fields",
    "org/thymeleaf/spring6/expression/Mvc",
    "org/thymeleaf/spring6/expression/RequestDataValues",
    "org/thymeleaf/spring6/expression/Themes",
]

/// The interfaces of the classes that the runtime has instead of class files,
/// which `Class.getInterfaces` answers from a table.
private let runtimeClassInterfaces = [
    "java/lang/Appendable", "java/lang/AutoCloseable", "java/lang/Iterable", "java/lang/Runnable",
    "java/lang/constant/Constable", "java/lang/constant/ConstantDesc", "java/lang/invoke/TypeDescriptor$OfField",
    "java/lang/reflect/AnnotatedElement", "java/lang/reflect/GenericDeclaration", "java/lang/reflect/Member",
    "java/time/temporal/TemporalUnit", "java/util/Collection", "java/util/SequencedCollection",
    "java/util/regex/MatchResult", "java/util/stream/BaseStream",
]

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
    externalOwnerSites: Bool = true
) -> ReachabilityResult {
    var copy = classes
    return computeReachability(
        entries: entries, classes: &copy, includeObjectToString: includeObjectToString,
        skipBody: skipBody, deadInvokes: deadInvokes, loadClass: nil,
        externalOwnerSites: externalOwnerSites)
}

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
    hints: [ReachabilityHint] = [],
    stopsAt: (_ caller: String, _ owner: String, _ member: (name: String, descriptor: String)?) -> Bool = {
        _, _, _ in false
    },
    hasRuntimeBody: (MethodRef) -> Bool = { _ in false },
    findServiceProviders: () -> [String: [String]] = { [:] },
    findClasses: (_ prefix: String) -> [String] = { _ in [] }
) -> ReachabilityResult {
    var result = ReachabilityResult()
    result.deadInvokes = deadInvokes
    var hierarchy = ClassHierarchy(classes: classes)
    var makesPrintStreams = false

    func ensureLoaded(_ name: String) {
        guard !hierarchy.isLoaded(name), let loadClass, name != printStreamClass || makesPrintStreams else { return }
        guard let classFile = try? loadClass(name) else { return }
        classes[name] = classFile
        hierarchy.add(classFile)
        // Method resolution walks the superclass and interface chains, and
        // layout reads inherited fields. Load those shells when a class is
        // loaded just to resolve a call as well as when it is reachable.
        if let superName = classFile.superClass { ensureLoaded(superName) }
        for interface in classFile.interfaces { ensureLoaded(interface) }
    }
    var queue: [MethodRef] = []
    // Override matching in both directions without quadratic scans:
    // `objectsByRoot` maps a class or interface to the classes of the objects
    // that a variable of its type can hold; `sitesByRoot` maps a receiver root
    // to its call sites.
    // The entries of the metadata that wait for a class, and those whose class
    // was found since.
    var hintsByCondition = Dictionary(grouping: hints.filter { $0.condition != nil }, by: { $0.condition! })
    var conditional: [ReachabilityHint] = []
    // What is found depends on the order of the search in places. These keep
    // the order of discovery, because a `Set` has another one in every run,
    // and a rebuild would then compile other methods than the build before.
    var objectsByRoot: [String: [String]] = [:]
    var sitesByRoot: [String: [VirtualSite]] = [:]
    var knownSites = Set<VirtualSite>()
    var classOrder: [String] = []

    /// Whether the program asks for packages, whose annotations are on a
    /// class named `package-info`.
    var usesPackages = false

    /// Whether the program reads annotations. `annotated` has the classes
    /// whose annotations are still to be followed.
    var readsAnnotations = false
    var annotated: [String] = []
    /// The classes of the program whose generic signatures it can ask for, and
    /// the ones that only a signature names. Those say what they extend, and
    /// nothing about their members.
    var signed: [String] = []
    var knownBySignature = Set<String>()
    var isReadingSignatures = false

    /// Whether the program asks for the interfaces of a class.
    var readsInterfaces = false

    /// Whether the program asks for the member classes of a class.
    var readsMemberClasses = false

    func noteMemberClasses(of name: String) {
        guard !isPlatformClassName(name) else { return }
        for member in hierarchy.classes[name]?.memberClasses ?? [] { noteClass(member) }
    }

    /// The program asks for the classes that a sealed one permits.
    var readsPermittedClasses = false
    func notePermittedClasses(of name: String) {
        for permitted in hierarchy.classes[name]?.permittedSubclasses ?? [] { noteClass(permitted) }
    }

    /// Keep the annotation types and the values of a class's annotations.
    func noteAnnotations(of name: String) {
        guard !isPlatformClassName(name), let classFile = hierarchy.classes[name] else { return }
        let names = AnnotationReflection.names(in: classFile)
        func present(_ names: Set<String>) -> [String] {
            names.sorted().filter { ensureLoaded($0); return hierarchy.isLoaded($0) }
        }
        for type in present(names.types) { noteClass(type) }
        for type in present(names.enums) { noteInitialized(type) }
        for type in present(names.classes) {
            noteClass(type)
            keepConstructors(of: type)
        }
    }

    /// `ServiceLoader` makes the providers of a service that files of the
    /// inputs name. The program has the service itself if it asks for one.
    var loadsServices = false
    var serviceProviders: [String: [String]] = [:]

    func keepProviders(of service: String) {
        for provider in serviceProviders[service] ?? [] {
            ensureLoaded(provider)
            guard let file = classes[provider] else { continue }
            noteClass(provider)
            let constructor = MethodRef(className: provider, name: "<init>", descriptor: "()V")
            guard file.accessFlags & 0x0400 == 0,
                file.methods.contains(where: {
                    $0.name == constructor.name && $0.descriptor == constructor.descriptor && $0.accessFlags & 0x0001 != 0
                })
            else { continue }
            result.serviceProviders.insert(provider)
            noteCall(constructor)
        }
    }

    /// Keep the methods of the JDK that expressions name, on every public class
    /// that the program has. Spring calls an override in any other class
    /// through the public class or interface that declares it.
    func keepExpressionMethods(of name: String) {
        guard name.hasPrefix("java/") || name.hasPrefix("javax/"), let file = hierarchy.classes[name],
            (file.nesting?.accessFlags ?? file.accessFlags) & 0x0001 != 0
        else { return }
        let isInterface = file.accessFlags & 0x0200 != 0
        for method in file.methods
        where method.accessFlags & 0x0001 != 0 && expressions.methods.contains(method.name) {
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
        guard let file = classes[name] else {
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
    var namedByText = Set<String>()
    var notedThreadIsVirtual = false
    func noteClass(_ name: String) {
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
                // The runtime throws it once the program has it.
                if name == patternErrorConstructor.className { noteCall(patternErrorConstructor) }
                if name == "java/util/logging/LogManager" {
                    for made in logManagerObjects where result.classesOfJDK.insert(made).inserted {
                        noteCall(MethodRef(className: made, name: "<init>", descriptor: "()V"))
                    }
                }
                if let file = hierarchy.classes[name],
                    file.attributes.contains(where: { $0.name == "RuntimeVisibleAnnotations" })
                        || file.methods.contains(where: { method in
                            method.attributes.contains { $0.name == "RuntimeVisibleAnnotations" }
                        })
                {
                    rootHandlerMethods(of: name)
                }
                keepThymeleafExpressionType(of: name)
                keepJacksonAccessors(of: name)
                keepSpringDataRepositoryMethods(of: name)
                keepSerializationConstructor(of: name)
                keepSerializationHooks(of: name)
                if readsAnnotations { annotated.append(name) }
                if readsMemberClasses { noteMemberClasses(of: name) }
                if readsPermittedClasses { notePermittedClasses(of: name) }
                if loadsServices { keepProviders(of: name) }
                // Register for override matching, and keep the superinterface
                // chain loaded. Codegen resolves NavigableMap.clear by walking
                // SortedMap, SequencedMap, and Map. A missing middle class
                // makes that lookup fail even though Map declares clear.
                if let superName = hierarchy.superclassName(of: name) {
                    if superName == printStreamClass { notePrintStreams() }
                    noteClass(superName)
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

    /// Keep the custom serialization methods declared by a reachable
    /// serializable class: its hooks, Externalizable methods and no-argument
    /// constructor, and a record's canonical constructor.
    func keepSerializationHooks(of name: String) {
        guard let file = hierarchy.classes[name], file.accessFlags & 0x0200 == 0,
            implementsSerializationInterface(name, "java/io/Serializable")
        else { return }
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
    var serializationConstructorsKept = Set<String>()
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
        noteClass(name)
        guard let file = hierarchy.classes[name], evenIfAbstract || file.accessFlags & 0x0400 == 0 || !externalOwnerSites,
            result.classesWithObjects.insert(name).inserted
        else { return }
        if !searchedMethods.isEmpty { keepSearchedMethods(searchedMethods, of: name) }
        // The walk stops at a superclass that is not loaded, such as
        // `java/lang/Record`, but every object is an `Object`.
        var seen = Set<String>()
        for root in ancestors(of: name, in: hierarchy) + ["java/lang/Object"] where seen.insert(root).inserted {
            objectsByRoot[root, default: []].append(name)
            for site in sitesByRoot[root] ?? [] {
                keepTarget(of: site, in: name)
            }
        }
    }

    // `Enum.valueOf(type, name)` initializes the enum its class token names,
    // as do `getEnumConstants` and the sets and maps of enum constants,
    // so that enum's `<clinit>` must be compiled. Tokens alone do not
    // initialize, so they wait here until such a call is reachable.
    var enumTokens: Set<String> = []
    var reachesEnumLookup = false
    var makesStandardStreams = false

    func isEnumType(_ name: String) -> Bool {
        (hierarchy.classes[name]?.accessFlags ?? 0) & 0x4000 != 0
    }

    func noteEnumToken(_ name: String) {
        guard isEnumType(name) else { return }
        if reachesEnumLookup {
            noteInitialized(name)
        } else {
            enumTokens.insert(name)
        }
    }

    func noteEnumLookup(caller: MethodRef) {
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

    /// The classes in a descriptor, including arrays and member classes.
    func descriptorClassNames(_ descriptor: String) -> [String] {
        descriptor.split(separator: ";").compactMap { part in
            part.firstIndex(of: "L").map { String(part[part.index(after: $0)...]) }
        }
    }

    /// Reflection on a class resolves the classes in its members' descriptors
    /// and signatures, even when no bytecode names them.
    var notedMemberTypes = Set<String>()
    func noteMemberTypes(of name: String) {
        ensureLoaded(name)
        guard let file = hierarchy.classes[name],
            notedMemberTypes.insert(name).inserted
        else { return }
        var names = Set<String>()
        for field in file.fields { names.formUnion(descriptorClassNames(field.descriptor)) }
        for method in file.methods { names.formUnion(descriptorClassNames(method.descriptor)) }
        names.formUnion(file.classesInSignatures(ofMembers: true))
        for type in names.sorted() where type != name {
            ensureLoaded(type)
            if hierarchy.isLoaded(type) {
                noteClass(type)
                result.namedClasses.insert(type)
            }
        }
    }

    /// Keep the public methods that a framework calls through reflection or a
    /// method lookup on an object of this class.
    func keepReflectivePublicMethods(of name: String) {
        ensureLoaded(name)
        guard let file = hierarchy.classes[name], !isPlatformClassName(name) else { return }
        result.namedClasses.insert(name)
        noteMemberTypes(of: name)
        for method in file.methods
        where method.name != "<init>" && method.name != "<clinit>"
            && method.accessFlags & 0x0001 != 0 && method.code != nil
        {
            noteCall(MethodRef(className: name, name: method.name, descriptor: method.descriptor))
        }
    }

    /// Thymeleaf's template expressions call expression objects such as
    /// `#fields` and `#temporals` through Spring EL by reflection. Its `#mvc`
    /// object also builds delegate classes by name and makes them with
    /// `Class.getDeclaredConstructor`.
    func keepThymeleafExpressionType(of name: String) {
        guard name.hasPrefix("org/thymeleaf/expression/")
            || thymeleafExpressionClasses.contains(name)
        else { return }
        guard let file = hierarchy.classes[name] else { return }
        keepReflectivePublicMethods(of: name)
        if name == "org/thymeleaf/spring6/expression/Mvc" {
            for member in file.memberClasses where member.hasPrefix(name + "$") {
                ensureLoaded(member)
                guard let memberFile = hierarchy.classes[member] else { continue }
                noteClass(member)
                noteMemberTypes(of: member)
                for method in memberFile.methods where method.name == "<init>" && method.code != nil {
                    noteCall(MethodRef(className: member, name: method.name, descriptor: method.descriptor))
                }
            }
        }
    }

    /// Jackson serializes actuator response types (endpoints, health, metrics,
    /// caches, mappings) by discovering their public accessors. The DTOs live
    /// in the framework's jars, so their methods are not otherwise reachable
    /// from bytecode.
    func keepJacksonAccessors(of name: String) {
        guard name.hasPrefix("org/springframework/boot/")
                && (name.contains("/actuate/") || name.contains("/health/")),
            let file = hierarchy.classes[name]
        else { return }
        result.namedClasses.insert(name)
        noteMemberTypes(of: name)
        for method in file.methods
        where method.name != "<init>" && method.name != "<clinit>"
            && method.accessFlags & 0x0009 == 0x0001 && method.code != nil
            && method.descriptor.hasPrefix("()")
            && method.descriptor != "()V"
        {
            noteCall(MethodRef(className: name, name: method.name, descriptor: method.descriptor))
        }
    }

    /// Spring Data type graph membership, cached for the many calls scanned.
    var springDataRepositoryTypes: [String: Bool] = [:]
    func conformsToSpringDataRepository(_ name: String) -> Bool {
        if let known = springDataRepositoryTypes[name] { return known }
        var seen = Set<String>()
        var pending = [name]
        var found = false
        while let next = pending.popLast() {
            guard seen.insert(next).inserted else { continue }
            if next == "org/springframework/data/repository/Repository" {
                found = true
                break
            }
            if isPlatformClassName(next) { continue }
            if let known = springDataRepositoryTypes[next] {
                if known { found = true; break }
                continue
            }
            ensureLoaded(next)
            guard let file = hierarchy.classes[next] else { continue }
            pending += file.interfaces
            if let superName = file.superClass, !isPlatformClassName(superName) {
                pending.append(superName)
            }
        }
        springDataRepositoryTypes[name] = found
        return found
    }

    var repositoryMethodNames = Set<String>()
    var repositoryImplementationClasses = Set<String>()

    /// Spring Data invokes the public method of a generated repository proxy on
    /// its target fragment class (usually `SimpleJpaRepository`) through
    /// `Method.invoke`. A call through a repository interface names the method;
    /// keep the matching public implementation methods.
    func keepRepositoryMethods(named names: Set<String>, of name: String) {
        ensureLoaded(name)
        guard let file = hierarchy.classes[name], !isPlatformClassName(name) else { return }
        result.namedClasses.insert(name)
        noteMemberTypes(of: name)
        for method in file.methods
        where method.name != "<init>" && method.name != "<clinit>"
            && method.accessFlags & 0x0001 != 0 && method.code != nil
            && names.contains(method.name)
        {
            noteCall(MethodRef(className: name, name: method.name, descriptor: method.descriptor))
        }
    }

    func keepRepositoryMethods(onImplementation name: String, named names: Set<String>) {
        var current: String? = name
        while let cls = current, !isPlatformClassName(cls) {
            keepRepositoryMethods(named: names, of: cls)
            current = hierarchy.classes[cls]?.superClass
        }
    }

    func noteSpringDataRepositoryCall(owner: String, name: String) {
        guard keepsNamedConstructors, !isPlatformClassName(owner),
            conformsToSpringDataRepository(owner)
        else { return }
        guard repositoryMethodNames.insert(name).inserted else { return }
        for implementation in repositoryImplementationClasses.sorted() {
            keepRepositoryMethods(onImplementation: implementation, named: [name])
        }
    }

    func keepSpringDataRepositoryMethods(of name: String) {
        guard keepsNamedConstructors, !isPlatformClassName(name),
            let file = hierarchy.classes[name], file.accessFlags & 0x0400 == 0,
            conformsToSpringDataRepository(name)
        else { return }
        repositoryImplementationClasses.insert(name)
        if !repositoryMethodNames.isEmpty {
            keepRepositoryMethods(onImplementation: name, named: repositoryMethodNames)
        }
    }

    /// A class that Spring MVC finds as a controller has handler methods
    /// called by reflection. Root them, inherited ones too.
    var rootedHandlerClasses = Set<String>()
    func rootHandlerMethods(of name: String) {
        guard rootedHandlerClasses.insert(name).inserted else { return }
        ensureLoaded(name)
        guard let file = hierarchy.classes[name], !isPlatformClassName(name) else { return }
        let classAnnotations = (try? runtimeAnnotations(
            of: file.attributes, pool: file.pool, source: name)) ?? []
        let isReflective = classAnnotations.contains {
            $0.type == "org/springframework/aot/hint/annotation/Reflective"
        }
        let isController = isReflective || classAnnotations.contains { annotation in
            [
                "org/springframework/stereotype/Controller",
                "org/springframework/web/bind/annotation/RestController",
                "org/springframework/web/bind/annotation/RequestMapping",
                "org/springframework/boot/actuate/endpoint/annotation/Endpoint",
            ].contains(annotation.type)
        }
        let handlerAnnotations: Set<String> = [
            "org/springframework/web/bind/annotation/RequestMapping",
            "org/springframework/web/bind/annotation/GetMapping",
            "org/springframework/web/bind/annotation/PostMapping",
            "org/springframework/web/bind/annotation/PutMapping",
            "org/springframework/web/bind/annotation/DeleteMapping",
            "org/springframework/web/bind/annotation/PatchMapping",
            "org/springframework/web/bind/annotation/ExceptionHandler",
            "org/springframework/web/bind/annotation/InitBinder",
            "org/springframework/web/bind/annotation/ModelAttribute",
            "org/springframework/aot/hint/annotation/Reflective",
            "org/springframework/web/bind/annotation/ResponseBody",
            "org/springframework/boot/actuate/endpoint/annotation/ReadOperation",
            "org/springframework/boot/actuate/endpoint/annotation/WriteOperation",
            "org/springframework/boot/actuate/endpoint/annotation/DeleteOperation",
            "org/springframework/boot/actuate/endpoint/annotation/Selector",
            "org/springframework/boot/actuate/endpoint/annotation/Endpoint",
        ]
        var classes: [(String, ClassFile)] = []
        var current: String? = name
        var seen = Set<String>()
        while let cls = current, seen.insert(cls).inserted, let owner = hierarchy.classes[cls] {
            classes.append((cls, owner))
            current = owner.superClass
        }
        for (cls, owner) in classes {
            for method in owner.methods where method.name != "<init>" && method.name != "<clinit>" {
                let annotations = (try? runtimeAnnotations(
                    of: method.attributes, pool: owner.pool, source: cls)) ?? []
                guard isController || annotations.contains(where: { handlerAnnotations.contains($0.type) }) else {
                    continue
                }
                result.namedClasses.insert(cls)
                noteMemberTypes(of: cls)
                noteCall(MethodRef(className: cls, name: method.name, descriptor: method.descriptor))
            }
        }
    }

    /// Methods that a framework calls reflectively on a configuration class,
    /// including an inherited one.
    var rootedConfigurationClasses = Set<String>()
    func rootConfigurationMethods(of name: String) {
        guard rootedConfigurationClasses.insert(name).inserted else { return }
        var classes: [(String, ClassFile)] = []
        var current: String? = name
        var seen = Set<String>()
        while let cls = current, seen.insert(cls).inserted, let file = hierarchy.classes[cls] {
            classes.append((cls, file))
            current = file.superClass
        }
        let entryAnnotations: Set<String> = [
            "org/springframework/context/annotation/Bean",
            "org/springframework/context/annotation/Lookup",
            "org/springframework/beans/factory/annotation/Autowired",
            "org/springframework/beans/factory/annotation/Value",
            "org/springframework/context/event/EventListener",
            "jakarta/annotation/PostConstruct",
            "jakarta/annotation/PreDestroy",
        ]
        var entries = Set<String>()
        for (cls, file) in classes {
            for method in file.methods where method.name != "<init>" && method.name != "<clinit>" {
                let annotations = (try? runtimeAnnotations(
                    of: method.attributes, pool: file.pool, source: cls)) ?? []
                if annotations.contains(where: { entryAnnotations.contains($0.type) }) {
                    entries.insert(method.name + method.descriptor)
                }
            }
        }
        for (cls, file) in classes {
            result.namedClasses.insert(cls)
            noteMemberTypes(of: cls)
            for method in file.methods where method.name == "<init>" {
                noteCall(MethodRef(className: cls, name: method.name, descriptor: method.descriptor))
            }
            for method in file.methods where method.name != "<init>" && method.name != "<clinit>" {
                let annotations = (try? runtimeAnnotations(
                    of: method.attributes, pool: file.pool, source: cls)) ?? []
                guard annotations.contains(where: { entryAnnotations.contains($0.type) })
                    || entries.contains(method.name + method.descriptor)
                else { continue }
                noteCall(MethodRef(className: cls, name: method.name, descriptor: method.descriptor))
            }
            for member in file.memberClasses {
                ensureLoaded(member)
                guard hierarchy.isLoaded(member), !isPlatformClassName(member),
                    let memberFile = hierarchy.classes[member]
                else { continue }
                let annotations = (try? runtimeAnnotations(
                    of: memberFile.attributes, pool: memberFile.pool, source: member)) ?? []
                let configuration = annotations.contains { annotation in
                    [
                        "org/springframework/context/annotation/Configuration",
                        "org/springframework/boot/autoconfigure/AutoConfiguration",
                        "org/springframework/context/annotation/Import",
                        "org/springframework/context/annotation/ImportResource",
                        "org/springframework/stereotype/Component",
                    ].contains(annotation.type)
                }
                if configuration {
                    rootConfigurationMethods(of: member)
                }
            }
        }
    }

    /// A `Class.getMethod` call names a method and often a class nearby. Root
    /// the method on the non-platform classes that the same class names and
    /// that share its archive, as Hibernate's validation integrator does.
    func keepReflectionGetMethod(
        target: MemberTarget, insn: Instruction, code: CodeAttribute, classFile: ClassFile
    ) {
        guard target.owner == "java/lang/Class",
            ["getMethod", "getDeclaredMethod"].contains(target.name),
            target.descriptor.hasPrefix("(Ljava/lang/String;"),
            let position = code.instructions.firstIndex(where: { $0.offset == insn.offset })
        else { return }
        var methodName: String?
        var receiverClasses = Set<String>()
        var passedCall = false
        for earlier in code.instructions[..<position].suffix(32).reversed() {
            if passedCall { break }
            switch earlier.opcode {
            case .invokevirtual, .invokestatic, .invokespecial, .invokeinterface, .invokedynamic:
                if methodName != nil { passedCall = true }
                continue
            default:
                break
            }
            guard case .constantPool(let index) = earlier.operand,
                let entry = try? classFile.pool.entry(at: index, source: classFile.thisClass)
            else { continue }
            switch entry {
            case .class(let nameIndex):
                if methodName != nil,
                    let name = try? classFile.pool.utf8(at: nameIndex, source: classFile.thisClass),
                    !name.hasPrefix("[")
                {
                    receiverClasses.insert(name)
                }
            case .string(let textIndex):
                if methodName == nil,
                    let text = try? classFile.pool.utf8(at: textIndex, source: classFile.thisClass),
                    !text.isEmpty, !isQualifiedName(text), text.count < 160
                {
                    methodName = text
                }
            default:
                break
            }
        }
        guard let methodName else { return }
        var candidates = Set<String>()
        for index in 1 ..< max(1, classFile.pool.count) {
            guard let entry = try? classFile.pool.entry(at: index, source: classFile.thisClass) else { continue }
            let text: String?
            switch entry {
            case .class(let nameIndex):
                text = try? classFile.pool.utf8(at: nameIndex, source: classFile.thisClass)
            case .string(let textIndex):
                text = try? classFile.pool.utf8(at: textIndex, source: classFile.thisClass)
            default:
                text = nil
            }
            guard let text, text.count < 200, !text.hasPrefix("[") else { continue }
            let name = text.contains("/") ? text : text.replacingOccurrences(of: ".", with: "/")
            guard isQualifiedName(text) || text.contains("/") else { continue }
            candidates.insert(name)
        }
        for candidate in candidates.sorted() {
            let platform = isPlatformClassName(candidate)
            if !platform, let sameArchive, !sameArchive(classFile.thisClass, candidate) { continue }
            ensureLoaded(candidate)
            guard hierarchy.isLoaded(candidate) else {
                if receiverClasses.contains(candidate) {
                    result.reflectedExternalMethods[candidate, default: []].insert(methodName)
                }
                continue
            }
            keepNamedMethod(on: candidate, named: methodName)
        }
    }

    /// Spring definitions can name a factory method by text and class literal.
    /// Keep that method on the class and its ancestors.
    var keptNamedMethods = Set<String>()
    func keepNamedMethod(on className: String, named methodName: String) {
        ensureLoaded(className)
        guard hierarchy.isLoaded(className),
            keptNamedMethods.insert(className + "\0" + methodName).inserted
        else { return }
        result.namedClasses.insert(className)
        let chain = [className] + hierarchy.superclassChain(of: className).dropFirst()
            + hierarchy.orderedInterfaces(of: className)
        for owner in chain {
            guard let file = hierarchy.classes[owner] else { continue }
            noteMemberTypes(of: owner)
            for method in file.methods where method.name == methodName {
                result.namedClasses.insert(owner)
                noteCall(MethodRef(className: owner, name: method.name, descriptor: method.descriptor))
            }
        }
    }

    /// `makesObjects` is false when only a static member is used.
    /// See `ReachabilityHint`. A class that metadata names can be found by
    /// name, which runs its initializer.
    func follow(_ hint: ReachabilityHint) {
        ensureLoaded(hint.type)
        guard hierarchy.isLoaded(hint.type) else { return }
        noteMemberTypes(of: hint.type)
        if hint.presentOnly {
            noteClass(hint.type)
            result.namedClasses.insert(hint.type)
            return
        }
        noteInitialized(hint.type, makesObjects: false)
        result.namedClasses.insert(hint.type)
        if hint.allConstructors { rootConfigurationMethods(of: hint.type) }
        guard hint.allConstructors || hint.publicConstructors || hint.allMethods || hint.publicMethods
            || !hint.methods.isEmpty
        else { return }
        var found = Set<String>()
        for owner in ancestors(of: hint.type, in: hierarchy) {
            guard let file = hierarchy.classes[owner] else { continue }
            for method in file.methods
            where hint.includes(method, inherited: owner != hint.type)
                && found.insert(method.name + method.descriptor).inserted
            {
                // The method belongs to the class that declares it.
                if !isPlatformClassName(owner) { result.namedClasses.insert(owner) }
                // A call through reflection runs the method of the object.
                if method.name != "<init>", method.accessFlags & 0x000A == 0 {
                    recordSite(VirtualSite(
                        receiverRoot: hint.type, name: method.name, descriptor: method.descriptor,
                        isInterface: hierarchy.isInterface(hint.type)))
                } else if method.name != "<init>" || file.accessFlags & 0x0400 == 0 {
                    noteCall(MethodRef(className: owner, name: method.name, descriptor: method.descriptor))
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

    /// The names of methods that code picks from all those of a class, to call
    /// them on an object that it knows nothing about.
    var searchedMethods = Set<String>()

    func noteSearchedMethod(_ name: String) {
        guard searchedMethods.insert(name).inserted else { return }
        for type in result.classesWithObjects.sorted() { keepSearchedMethods([name], of: type) }
    }

    func keepSearchedMethods(_ names: Set<String>, of type: String) {
        guard !isPlatformClassName(type) else { return }
        var hint = ReachabilityHint(type: type)
        hint.methods = names.sorted().map { .init(name: $0, parameters: nil) }
        follow(hint)
    }

    func noteInitialized(_ name: String, makesObjects: Bool = true) {
        noteClass(name)
        guard hierarchy.isLoaded(name) else { return }
        if makesObjects { noteObjects(of: name) }
        if !usesThreadPool, ThreadPoolUse.isTask(name, hierarchy: hierarchy) { noteThreadPool() }
        if result.initializedClasses.contains(name) { return }
        result.initializedClasses.insert(name)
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
        if runsPrivilegedActions(name), classes[name]?.interfaces.contains(privilegedExceptionAction) == true {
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
            }
        }
    }

    /// The interfaces of a class that its initialization initializes too.
    func enqueueInterfaceClinits(of name: String) {
        for interface in classes[name]?.interfaces ?? [] { noteClass(interface) }
        for interface in hierarchy.initializedInterfaces(of: name) { enqueueClinit(interface) }
    }

    /// See `needsPrintStreamClass`.
    func notePrintStreams() {
        guard !makesPrintStreams else { return }
        makesPrintStreams = true
        for method in printStreamMethods { noteCall(method) }
    }

    /// See `ThreadPoolUse`.
    var usesThreadPool = false
    var scansBeforePool: [MethodRef] = []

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
        guard let file = classes[name], file.accessFlags & 0x0400 == 0,
            hierarchy.superclassChain(of: name).contains("java/lang/Throwable")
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
        let chain = hierarchy.superclassChain(of: name)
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
        if classes[name]?.methods.contains(where: {
            $0.name == "<clinit>" && $0.descriptor == "()V"
        }) == true {
            enqueue(MethodRef(className: name, name: "<clinit>", descriptor: "()V"))
        }
    }

    func enqueue(_ ref: MethodRef) {
        if result.methods.contains(ref) || hasRuntimeBody(ref) { return }
        if ref.className == "java/math/BigInteger", ref.name.hasPrefix("parallel") { noteThreadPool() }
        result.methods.insert(ref)
        result.foundIn[ref] = scanned
        noteClass(ref.className)
        if let classFile = classes[ref.className] {
            for interface in classFile.interfaces {
                noteClass(interface)
            }
            if let superName = classFile.superClass {
                noteClass(superName)
            }
        }
        queue.append(ref)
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
        let resolved = hierarchy.method(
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
            result.externalClasses.insert(extRef.className)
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
    func keepTarget(of site: VirtualSite, in className: String) {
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
        let resolved = hierarchy.method(
            in: className, name: site.name, descriptor: site.descriptor, kind: kind)
        guard case .found(let definingClass, let method) = resolved else { return }
        if method.code != nil {
            enqueue(MethodRef(className: definingClass, name: site.name, descriptor: site.descriptor))
        } else if method.accessFlags & 0x0100 != 0 {
            noteHookEdges(owner: definingClass, name: site.name, descriptor: site.descriptor)
        }
    }

    func recordSite(_ site: VirtualSite) {
        guard knownSites.insert(site).inserted else { return }
        sitesByRoot[site.receiverRoot, default: []].append(site)
        for name in objectsByRoot[site.receiverRoot] ?? [] {
            keepTarget(of: site, in: name)
        }
    }

    /// Keep what a runtime hook calls behind the bytecode's back.
    func noteHookEdges(caller: String? = nil, owner: String, name: String, descriptor: String) {
        if owner == "java/lang/Class" && name.hasPrefix("getResource")
            || owner == "jdk/internal/loader/BootLoader" && name.hasPrefix("findResource")
            || owner == serviceLoader && caller != zoneProviders
        { result.findsResources = true }
        if owner == serviceLoader, caller != zoneProviders, !loadsServices {
            loadsServices = true
            serviceProviders = findServiceProviders()
            for name in classOrder { keepProviders(of: name) }
        }
        if owner == "java/lang/Class", name == "getPackage", !usesPackages {
            usesPackages = true
            for name in classOrder { notePackage(of: name) }
        }
        if owner == "java/lang/Class", name == "getDeclaredClasses", !readsMemberClasses {
            readsMemberClasses = true
            for name in classOrder { noteMemberClasses(of: name) }
        }
        if owner == "java/lang/Class", name == "getPermittedSubclasses", !readsPermittedClasses {
            readsPermittedClasses = true
            for name in classOrder { notePermittedClasses(of: name) }
        }
        if owner == "java/lang/reflect/Proxy", name == "newProxyInstance" { result.makesProxies = true }
        if owner == "java/lang/Class", name == "getInterfaces", !readsInterfaces {
            readsInterfaces = true
            for name in runtimeClassInterfaces { noteClass(name) }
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

    /// A static field can be a constant of an interface that a superclass
    /// implements, or that one of those extends.
    func noteConstantOwner(of field: MemberTarget) {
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

    /// Classes whose constructors `keepConstructors` already handled. A type
    /// can enter `namedClasses` as a member type before an annotation asks for
    /// its constructors.
    var keptConstructors = Set<String>()

    /// Configuration-property classes and their nested property types, whose
    /// constructors and accessors Spring's binder finds by reflection.
    var keptPropertyTypes = Set<String>()
    func keepPropertyType(of name: String, topLevel: String, isTop: Bool = false) {
        ensureLoaded(name)
        guard let file = hierarchy.classes[name], !isPlatformClassName(name),
            keptPropertyTypes.insert(name).inserted
        else { return }
        noteClass(name)
        result.namedClasses.insert(name)
        noteMemberTypes(of: name)
        for method in file.methods where method.name == "<init>" || (
            method.accessFlags & 0x0009 == 0x0001 && method.code != nil)
        {
            noteCall(MethodRef(className: name, name: method.name, descriptor: method.descriptor))
        }
        var nested = Set<String>()
        for field in file.fields { nested.formUnion(descriptorClassNames(field.descriptor)) }
        nested.formUnion(file.classesInSignatures(ofMembers: true))
        let prefix = topLevel + "$"
        for type in nested.sorted() where type != name && type.hasPrefix(prefix) {
            keepPropertyType(of: type, topLevel: topLevel)
        }
    }

    func isConfigurationProperties(_ file: ClassFile) -> Bool {
        let annotations = (try? runtimeAnnotations(
            of: file.attributes, pool: file.pool, source: file.thisClass)) ?? []
        return annotations.contains { $0.type == "org/springframework/boot/context/properties/ConfigurationProperties" }
    }

    /// A framework makes objects of the classes it names.
    func keepConstructors(of name: String) {
        guard keepsNamedConstructors else { return }
        if isPlatformClassName(name) {
            result.namedPlatformInterfaces.insert(name)
            return
        }
        ensureLoaded(name)
        guard let classFile = hierarchy.classes[name], !keptConstructors.contains(name) else { return }
        noteMemberTypes(of: name)
        // The handler of a proxy calls the methods of an interface by
        // reflection. The calls that reach the proxy keep their code.
        if classFile.accessFlags & 0x2200 == 0x0200 {
            keptConstructors.insert(name)
            result.namedClasses.insert(name)
            for parent in classFile.interfaces { keepConstructors(of: parent) }
            return
        }
        guard classFile.accessFlags & 0x0600 == 0 else { return }
        keptConstructors.insert(name)
        result.namedClasses.insert(name)
        for method in classFile.methods where method.name == "<init>" {
            noteCall(MethodRef(className: name, name: method.name, descriptor: method.descriptor))
        }
        rootConfigurationMethods(of: name)
        keepSetters(of: classFile)
        if isConfigurationProperties(classFile) {
            keepPropertyType(of: name, topLevel: name)
        }
    }

    /// `ResourceBundle.getBundle` makes objects of the classes that have the
    /// name it gets, with those of locales after it. It also finds files.
    func followBundles(_ text: Int, before constant: Instruction, in code: CodeAttribute, of classFile: ClassFile) {
        guard let position = code.instructions.firstIndex(where: { $0.offset == constant.offset }),
            code.instructions[(position + 1)...].prefix(8).contains(where: { insn in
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
        for name in Set(findClasses(base + "_") + (hierarchy.isLoaded(base) ? [base] : [])).sorted() {
            var hint = ReachabilityHint(type: name)
            hint.publicConstructors = true
            follow(hint)
        }
    }

    /// The class that a text constant names. A class of the program can be
    /// made by that name only. One of the JDK counts if the constant is an
    /// argument of `Class.forName`. AspectJ falls back
    /// to its own way to trace if `java.util.logging` cannot be used.
    func classForName(
        _ text: Int, before constant: Instruction, in code: CodeAttribute, of classFile: ClassFile
    ) -> String? {
        guard let text = try? classFile.pool.utf8(at: text, source: classFile.thisClass), !text.hasPrefix("["),
            text != "org.aspectj.weaver.tools.Jdk14TraceFactory"
        else { return nil }
        let name = text.replacingOccurrences(of: ".", with: "/")
        // The program can pass the name on before something looks it up.
        // A framework library often contains class names as plain text, such
        // as security blacklists. Only application code gets this broad
        // lookup; library code must name the class right where it loads it.
        if keepsNamedConstructors, isQualifiedName(text), !isPlatformClassName(name) {
            let fromApplication = namedTextClasses?.contains(classFile.thisClass) ?? true
            let sameInput = sameArchive?(classFile.thisClass, name) ?? false
            if fromApplication || sameInput {
                ensureLoaded(name)
                if hierarchy.isLoaded(name) { return name }
            }
        }
        guard let position = code.instructions.firstIndex(where: { $0.offset == constant.offset }) else { return nil }
        // `forName(name, initialize, loader)` has the other arguments in between.
        for insn in code.instructions[(position + 1)...].prefix(6) {
            switch (insn.opcode, insn.operand) {
            case (.invokestatic, .constantPool(let index)):
                guard let target = methodTarget(classFile: classFile, index: index, source: classFile.thisClass)
                else { return nil }
                if target.owner == "java/lang/Class", target.name == "forName" { return name }
                guard target.descriptor.hasPrefix("()") else { return nil }
            case (.invokevirtual, .constantPool(let index)):
                guard let target = methodTarget(classFile: classFile, index: index, source: classFile.thisClass)
                else { return nil }
                if target.owner == "java/lang/ClassLoader", target.name == "loadClass",
                    target.descriptor.hasPrefix("(Ljava/lang/String;")
                {
                    return name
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
        _ text: Int, before constant: Instruction, in code: CodeAttribute, of classFile: ClassFile
    ) -> String? {
        guard let text = try? classFile.pool.utf8(at: text, source: classFile.thisClass),
            text.contains("."), !text.hasPrefix("["), isQualifiedName(text)
        else { return nil }
        let name = text.replacingOccurrences(of: ".", with: "/")
        guard isPlatformClassName(name), let position = code.instructions.firstIndex(where: { $0.offset == constant.offset })
        else { return nil }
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
    func isInitializedByCall(after constant: Instruction, in code: CodeAttribute, of classFile: ClassFile) -> Bool {
        guard let position = code.instructions.firstIndex(where: { $0.offset == constant.offset }) else { return false }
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

    /// It also sets the properties of those objects, by the names of the
    /// public setters, inherited ones included.
    func keepSetters(of classFile: ClassFile) {
        var next: ClassFile? = classFile
        while let current = next, !isPlatformClassName(current.thisClass) {
            for method in current.methods
            where method.accessFlags & 0x0009 == 0x0001 && method.name.hasPrefix("set") && method.name.count > 3 {
                guard let parsed = try? parseMethodDescriptor(method.descriptor), parsed.parameters.count == 1
                else { continue }
                result.setterClasses.insert(current.thisClass)
                noteCall(MethodRef(
                    className: current.thisClass, name: method.name, descriptor: method.descriptor))
            }
            guard let parent = current.superClass else { return }
            ensureLoaded(parent)
            next = hierarchy.classes[parent]
        }
    }

    /// See `standardStreamMethods`. Only a class that names `PrintStream` in
    /// a descriptor can have one of the two streams.
    func noteStandardStreams(caller: ClassFile, owner: String, descriptor: String) {
        guard !makesStandardStreams, owner == "java/io/OutputStream" || descriptor.contains("Ljava/io/OutputStream;"),
            caller.pool.allEntries(source: caller.thisClass).contains(where: {
                if case .utf8(let text) = $0.entry { return text.contains("Ljava/io/PrintStream;") }
                return false
            })
        else { return }
        makesStandardStreams = true
        for method in standardStreamMethods { noteCall(method) }
    }

    /// A call of a method with a body.
    func noteCall(_ ref: MethodRef) {
        ensureLoaded(ref.className)
        guard case .found(let definingClass, let method) = hierarchy.method(
            in: ref.className, name: ref.name, descriptor: ref.descriptor, kind: .special),
            method.code != nil
        else { return }
        if ref.name == "<init>" { noteInitialized(ref.className) }
        // `valueOf` reads the constants.
        if ref.name == "valueOf", classes[definingClass]?.superClass == "java/lang/Enum" { noteInitialized(definingClass) }
        enqueue(MethodRef(className: definingClass, name: ref.name, descriptor: ref.descriptor))
    }

    var scanned: MethodRef?

    func scan(_ ref: MethodRef) {
        scanned = ref
        guard let classFile = classes[ref.className] else { return }
        guard let method = classFile.methods.first(where: {
            $0.name == ref.name && $0.descriptor == ref.descriptor
        }) else { return }
        guard let code = method.code else { return }
        noteHookEdges(owner: ref.className, name: ref.name, descriptor: ref.descriptor)
        if let skipBody, skipBody(ref, method) { return }
        for hint in providedServices(by: ref, in: classFile, code: code) {
            guard let condition = hint.condition else { continue }
            if result.classes.contains(condition) {
                conditional.append(hint)
            } else {
                hintsByCondition[condition, default: []].append(hint)
            }
        }
        for insn in code.instructions {
            if !makesPrintStreams, needsPrintStreamClass(insn, in: classFile) { notePrintStreams() }
            if !usesThreadPool, let call = ThreadPoolUse(insn, in: classFile, caller: ref) {
                scansBeforePool.append(ref)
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
                guard let target = methodTarget(
                    classFile: classFile, index: index, source: ref.className) else { continue }
                // A constant-format proof dropped this edge. Do not enqueue
                // the callee or record a virtual site, and do not keep the
                // owner alive solely because of the invoke.
                if deadInvokes.conversion(
                    caller: ref, owner: target.owner, name: target.name,
                    descriptor: target.descriptor) != nil
                {
                    continue
                }
                noteSpringDataRepositoryCall(owner: target.owner, name: target.name)
                let isBeanDefinitionFactory =
                    (target.owner.hasSuffix("BeanDefinitionBuilder") || target.owner.hasSuffix("RootBeanDefinition"))
                    && (["rootBeanDefinition", "genericBeanDefinition", "<init>"].contains(target.name)
                        || target.owner.hasSuffix("BeanDefinitionBuilder") && target.name == "setFactoryMethod")
                    && target.descriptor.contains("Ljava/lang/String;")
                if isBeanDefinitionFactory {
                    var namedClass: String?
                    var namedMethod: String?
                    let position = code.instructions.firstIndex(where: { $0.offset == insn.offset }) ?? 0
                    let previous = code.instructions[..<position].suffix(48).reversed()
                    var sawMethodString = false
                    for earlier in previous {
                        guard case .constantPool(let poolIndex) = earlier.operand,
                            let entry = try? classFile.pool.entry(at: poolIndex, source: classFile.thisClass)
                        else { continue }
                        switch entry {
                        case .class(let nameIndex) where namedClass == nil:
                            if let text = try? classFile.pool.utf8(at: nameIndex, source: classFile.thisClass) {
                                namedClass = text
                            }
                        case .string(let textIndex):
                            guard let text = try? classFile.pool.utf8(at: textIndex, source: classFile.thisClass),
                                !text.isEmpty, text.count < 160
                            else { continue }
                            if target.name == "setFactoryMethod" {
                                if !sawMethodString {
                                    namedMethod = text
                                    sawMethodString = true
                                } else if namedClass == nil, isQualifiedName(text) {
                                    let candidate = text.replacingOccurrences(of: ".", with: "/")
                                    ensureLoaded(candidate)
                                    if hierarchy.isLoaded(candidate) { namedClass = candidate }
                                }
                            } else if namedMethod == nil, !isQualifiedName(text) {
                                namedMethod = text
                            }
                        default: break
                        }
                    }
                    if let namedClass, let namedMethod {
                        keepNamedMethod(on: namedClass, named: namedMethod)
                    }
                }
                keepReflectionGetMethod(target: target, insn: insn, code: code, classFile: classFile)
                if (target.owner == "org/jboss/logging/Logger" && target.name == "getMessageLogger")
                    || (target.owner == "org/jboss/logging/Messages" && target.name == "getBundle")
                {
                    var types = Set<String>()
                    let position = code.instructions.firstIndex(where: { $0.offset == insn.offset }) ?? 0
                    for previous in code.instructions[..<position].suffix(16) {
                        guard case .constantPool(let poolIndex) = previous.operand,
                            case .class(let nameIndex)? = try? classFile.pool.entry(
                                at: poolIndex, source: classFile.thisClass),
                            let type = try? classFile.pool.utf8(at: nameIndex, source: classFile.thisClass)
                        else { continue }
                        types.insert(type)
                    }
                    for type in types.sorted() {
                        for name in findClasses(type + "_") where name.contains("$logger") || name.contains("$bundle") {
                            ensureLoaded(name)
                            guard let file = hierarchy.classes[name] else { continue }
                            result.namedClasses.insert(name)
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
                ensureLoaded(target.owner)
                noteHookEdges(
                    caller: ref.className,
                    owner: insn.opcode == .invokestatic ? target.owner : hierarchy.threadMethodOwner(
                        target.owner, name: target.name, descriptor: target.descriptor,
                        kind: insn.opcode == .invokespecial ? .special : .virtual),
                    name: target.name, descriptor: target.descriptor)
                noteStandardStreams(caller: classFile, owner: target.owner, descriptor: target.descriptor)
                if isMemberLookup(owner: target.owner, name: target.name),
                    let hint = membersFound(by: insn.offset, in: method, of: classFile)
                {
                    follow(hint)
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
                let resolved = hierarchy.method(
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
                    if targetMethod.accessFlags & 0x0100 != 0, !isPlatformClassName(definingClass) {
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
                    result.externalClasses.insert(extRef.className)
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
                guard let target = methodTarget(
                    classFile: classFile, index: index, source: ref.className) else { continue }
                if deadInvokes.conversion(
                    caller: ref, owner: target.owner, name: target.name,
                    descriptor: target.descriptor) != nil
                {
                    continue
                }
                noteSpringDataRepositoryCall(owner: target.owner, name: target.name)
                noteHookEdges(
                    caller: ref.className, owner: target.owner, name: target.name, descriptor: target.descriptor)
                if stopsAt(ref.className, target.owner, (target.name, target.descriptor)) { continue }
                ensureLoaded(target.owner)
                let resolved = hierarchy.method(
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
                    result.externalClasses.insert(extRef.className)
                }
                recordSite(VirtualSite(
                    receiverRoot: target.owner, name: target.name,
                    descriptor: target.descriptor, isInterface: true))
            case (.getstatic, .constantPool(let index)),
                (.putstatic, .constantPool(let index)):
                if var field = fieldTarget(
                    classFile: classFile, index: index, source: ref.className), !stopsAt(ref.className, field.owner, nil)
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
                if let field = fieldTarget(
                    classFile: classFile, index: index, source: ref.className)
                {
                    noteClass(field.owner)
                }
            case (.new_, .constantPool(let index)):
                if let name = classTarget(
                    classFile: classFile, index: index, source: ref.className), !stopsAt(ref.className, name, nil)
                {
                    noteInitialized(name)
                }
            case (.checkcast, .constantPool(let index)),
                (.instanceof, .constantPool(let index)),
                (.anewarray, .constantPool(let index)):
                if let name = classTarget(
                    classFile: classFile, index: index, source: ref.className)
                {
                    noteClass(name)
                }
            case (.multianewarray, .multiArray(let index, _)):
                if let name = classTarget(
                    classFile: classFile, index: index, source: ref.className)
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
                        if keepsNamedConstructors, name == "javax/management/MBeanServerBuilder" {
                            let ctor = MethodRef(className: name, name: "<init>", descriptor: "()V")
                            if hierarchy.classes[name]?.methods.contains(where: {
                                $0.name == ctor.name && $0.descriptor == ctor.descriptor && $0.code != nil
                            }) == true {
                                noteCall(ctor)
                            }
                        }
                        // XPath's built-in function table makes each function
                        // class with its public no-arg constructor through
                        // reflection.
                        var keepsPublicConstructor =
                            ref.className == "com/sun/org/apache/xpath/internal/compiler/FunctionTable"
                        // `ObjectPool(Class)` stores a class literal and
                        // calls its public no-arg constructor through
                        // reflection (StringBufferPool and friends).
                        if !keepsPublicConstructor,
                            let position = code.instructions.firstIndex(where: { $0.offset == insn.offset })
                        {
                            for next in code.instructions[(position + 1)...].prefix(6) {
                                guard case .constantPool(let ctorIndex) = next.operand,
                                    let target = methodTarget(
                                        classFile: classFile, index: ctorIndex, source: ref.className),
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
                        if isInitializedByCall(after: insn, in: code, of: classFile) {
                            noteInitialized(name, makesObjects: false)
                        }
                    }
                case .string(let text):
                    followBundles(text, before: insn, in: code, of: classFile)
                    if let provider = factoryProviderClass(text, before: insn, in: code, of: classFile) {
                        ensureLoaded(provider)
                        if hierarchy.isLoaded(provider) {
                            noteClass(provider)
                            noteCall(MethodRef(className: provider, name: "<init>", descriptor: "()V"))
                            noteInitialized(provider)
                        }
                    }
                    if let name = classForName(text, before: insn, in: code, of: classFile) {
                        if keepsNamedConstructors {
                            noteClass(name)
                            keepConstructors(of: name)
                        }
                        // It makes the tables of a language by their names.
                        if ref.className == "sun/util/resources/LocaleData" {
                            var hint = ReachabilityHint(type: name)
                            hint.publicConstructors = true
                            follow(hint)
                        }
                        // It runs the initializer too, if the class is in the program.
                        namedByText.insert(name)
                        if result.classes.contains(name) { noteInitialized(name) }
                    }
                case .methodHandle(let kind, let refIndex):
                    recordHandle(
                        kind: kind, refIndex: refIndex, classFile: classFile,
                        source: ref.className, hierarchy: hierarchy, ensureLoaded: ensureLoaded,
                        result: &result, queue: &queue)
                default:
                    break
                }
            case (.invokedynamic, .invokeDynamic(let poolIndex)):
                result.dynamicSites.insert(DynamicSite(
                    className: ref.className, methodName: ref.name,
                    descriptor: ref.descriptor, offset: insn.offset))
                if case .site(let site) = parseLambdaMetafactory(
                    classFile: classFile, invokeDynamicIndex: poolIndex)
                {
                    followLambda(site)
                    if keepsNamedConstructors, !isPlatformClassName(ref.className),
                        isPlatformClassName(site.interfaceName)
                    {
                        result.namedPlatformInterfaces.insert(site.interfaceName)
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
    for entry in entries {
        noteInitialized(entry.className)
        enqueue(entry)
    }
    for type in expressions.types.sorted() { keepExpressionType(type) }
    for hint in hints where hint.condition == nil { follow(hint) }
    let entryClasses = Set(entries.map(\.className))
    while true {
        if let next = queue.popLast() {
            scan(next)
        } else if let next = conditional.popLast() {
            follow(next)
        } else if let next = annotated.popLast() {
            noteAnnotations(of: next)
        } else if let next = signed.popLast() {
            noteSignatures(of: next)
        } else {
            guard keepsNamedConstructors, result.makesProxies else { return result }
            // Reflection answers with all methods of an interface or with
            // none, so the types of all of them have to be there.
            let interfaces = proxiedPlatformInterfaces(
                of: entryClasses.union(result.namedClasses), making: entries, in: result,
                classes: hierarchy.classes)
            let types = interfaces.subtracting(result.proxiedPlatformInterfaces).sorted().flatMap {
                hierarchy.classes[$0]?.methods.flatMap { signatureClasses(of: $0.descriptor) } ?? []
            }
            result.proxiedPlatformInterfaces = interfaces
            if types.isEmpty { return result }
            for type in types { noteClass(type) }
        }
    }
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
/// classes: `http` and `https`.
public let urlHandlers = ["http", "https"].map {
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

/// What is wrong with a regular expression.
public let patternErrorConstructor = MethodRef(
    className: "java/util/regex/PatternSyntaxException", name: "<init>",
    descriptor: "(Ljava/lang/String;Ljava/lang/String;I)V")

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
        guard !isPlatformClassName(classFile.thisClass),
            let target = methodTarget(classFile: classFile, index: index, source: classFile.thisClass)
        else { return false }
        return target.owner == printStreamClass && !["println", "print", "flush"].contains(target.name)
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
    /// If not empty, `check` gets the last of these fields instead: one of the
    /// receiver, then one of the object in it, and so on.
    public var checkedFields: [(owner: String, field: String)] = []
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
    case ("java/util/Currency$1", "java/lang/Class", "getResourceAsStream"):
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
    // The providers in modules; aborts when the JDK has some.
    case (_, moduleProviderIterator, "iteratorFor"):
        return MadeObject(
            method: MethodRef(
                className: "java/util/Collections", name: "emptyIterator", descriptor: "()Ljava/util/Iterator;"),
            argument: nil, check: "spacebound_service_check_modules",
            checkedFields: [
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

public let serviceLoader = "java/util/ServiceLoader"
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
        case ("java/util/Currency$1", _, _): return nil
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

private func runtimeHookEdges(caller: String?, owner: String, name: String, descriptor: String) -> HookEdges {
    var edges = HookEdges()
    // The runtime reads a CharSequence that a class defines as its text.
    if owner.hasPrefix("java/"), descriptor.contains("Ljava/lang/CharSequence;") {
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
    case ("sun/nio/fs/UnixNativeDispatcher", _), ("sun/nio/fs/BsdNativeDispatcher", _):
        // For a system call that fails.
        edges.calls.append(MethodRef(
            className: "sun/nio/fs/UnixException", name: "<init>", descriptor: "(I)V"))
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
    case (_, "printStackTrace") where descriptor == "(Ljava/io/PrintStream;)V":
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
