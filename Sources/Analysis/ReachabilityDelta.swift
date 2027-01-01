import ClassFile

// An edit of method bodies leaves the result of reachability as it was if each
// method that it reaches still does the same to it. A method does two things:
// its scan performs actions, and its calls of format and pattern methods are
// part of the proofs that drop calls. Both are found here for the old and the
// new class by the code that finds them in a build, so nothing says which
// instructions matter.

/// What some methods of one class do to reachability.
public struct ReachabilityEffects: Equatable {
    /// For each method with and without a thread pool, its actions. Places in
    /// the code are left out of those that a replay does not need them for.
    fileprivate var actions: [[UInt8]] = []
    fileprivate var formats: [FormatCollection] = []
    fileprivate var namesFormat = false
    fileprivate var namesPattern = false
    fileprivate var findsMethodsByName = false
    /// See `textsOfNames`. Names count only beside a type.
    fileprivate var typeTexts: [String] = []
    fileprivate var nameTexts: Set<String> = []
    /// The call sites of `invokedynamic`, which do keep their places.
    public fileprivate(set) var dynamicSites: Set<DynamicSite> = []
    /// The calls with a string that a method can look for a name in.
    public fileprivate(set) var textCalls: Set<String> = []
    /// Why these methods cannot be compared.
    public fileprivate(set) var unsupported: String?
    /// How many actions there are: what follows from the methods.
    public var count: Int { actions.count }

    public static func == (first: Self, second: Self) -> Bool {
        first.actions == second.actions && first.formats == second.formats
            && first.namesFormat == second.namesFormat && first.namesPattern == second.namesPattern
            && first.findsMethodsByName == second.findsMethodsByName && first.textCalls == second.textCalls
            && first.typeTexts == second.typeTexts && first.nameTexts == second.nameTexts
            && first.unsupported == second.unsupported
    }
}

/// What `methods`, all of `classFile`, do to reachability. `session` makes a
/// session with the classes of the build and `classFile` that has not run.
public func reachabilityEffects(
    of methods: [MethodRef], in classFile: ClassFile, classes: [String: ClassFile],
    session: () -> ReachabilitySession
) -> ReachabilityEffects {
    var effects = ReachabilityEffects()
    effects.namesFormat = formatCalls.areNamed(by: classFile)
    effects.namesPattern = patternCalls.areNamed(by: classFile)
    effects.findsMethodsByName = findsMethods(classFile)
    let texts = textsOfNames(in: classFile.pool, of: classFile.thisClass)
    effects.typeTexts = texts.types.sorted()
    if !texts.types.isEmpty { effects.nameTexts = texts.names }
    for pool in [false, true] {
        for (method, actions) in zip(methods, session().recordedActions(of: methods, usesThreadPool: pool)) {
            guard let actions else {
                effects.unsupported = "a reached method has no code"
                return effects
            }
            // Which method the actions are of.
            effects.actions.append(Array("\(method.name)\(method.descriptor)".utf8))
            for action in actions {
                var compared = action
                switch action {
                case .recordDynamicSite(let site):
                    effects.dynamicSites.insert(site)
                    compared = .recordDynamicSite(DynamicSite(
                        className: site.className, methodName: site.methodName, descriptor: site.descriptor,
                        offset: 0))
                case .textCall(let owner, let name, let descriptor, _):
                    effects.textCalls.insert(name + descriptor)
                    compared = .textCall(owner: owner, name: name, descriptor: descriptor, offset: 0)
                // A replay of these reads the code of the method again.
                case .passedName: effects.unsupported = "a method passes on a name that it looks for"
                case .methodHandle: effects.unsupported = "a method loads a method handle"
                case .springBeanDefinitionFactory, .reflectionGetMethod:
                    effects.unsupported = "a method looks up a method by name"
                case .reflectionInference: effects.unsupported = "reflection is inferred from a method"
                default: break
                }
                effects.actions.append(encodeAction(compared))
            }
        }
    }
    for method in methods {
        let one: Set<MethodRef> = [method]
        effects.formats.append(collectFormatUses(methods: one, classes: classes))
        effects.formats.append(collectFormatUses(methods: one, classes: classes, of: patternCalls))
    }
    return effects
}

/// The bytes of a result, and the result of such bytes, or nil if they are not
/// of one. Every field is here: `ReachabilityDeltaTests` counts them.
public func encodeReachabilityResult(_ result: ReachabilityResult) -> [UInt8] {
    let table = SummaryStringTable()
    var body = SummaryWriter()
    body.stringTable = table
    func methods(_ values: some Collection<MethodRef>) {
        body.u32(UInt32(values.count))
        for value in values.sorted(by: methodOrder) { body.methodRef(value) }
    }
    func names(_ values: Set<String>) { body.strings(values.sorted()) }
    func members(_ values: [String: Set<String>]) {
        body.u32(UInt32(values.count))
        for key in values.keys.sorted() {
            body.string(key)
            names(values[key]!)
        }
    }
    let requirements = result.reflection.map { requirement, origins -> ([UInt8], [[UInt8]]) in
        var key = SummaryWriter()
        switch requirement.target {
        case .type(let name): key.u8(0); key.string(name)
        case .method(let ref): key.u8(1); key.methodRef(ref)
        case .field(let owner, let name, let descriptor):
            key.u8(2); key.string(owner); key.string(name); key.string(descriptor)
        }
        key.string(requirement.capability.rawValue)
        let values = origins.map { origin -> [UInt8] in
            var value = SummaryWriter()
            value.string(origin.reason)
            value.bool(origin.member != nil)
            if let member = origin.member { value.methodRef(member) }
            value.bool(origin.parameter != nil)
            value.int(origin.parameter ?? 0)
            value.optionalString(origin.property)
            value.optionalString(origin.source)
            value.bool(origin.offset != nil)
            value.int(origin.offset ?? 0)
            return value.bytes
        }
        return (key.bytes, values.sorted { $0.lexicographicallyPrecedes($1) })
    }.sorted { $0.0.lexicographicallyPrecedes($1.0) }
    body.u32(UInt32(requirements.count))
    for (key, origins) in requirements {
        body.u32(UInt32(key.count))
        body.bytes += key
        body.u32(UInt32(origins.count))
        for origin in origins {
            body.u32(UInt32(origin.count))
            body.bytes += origin
        }
    }
    methods(result.methods)
    body.u32(UInt32(result.foundIn.count))
    for key in result.foundIn.keys.sorted(by: methodOrder) {
        body.methodRef(key)
        body.methodRef(result.foundIn[key]!)
    }
    names(result.classes)
    names(result.initializedClasses)
    names(result.classesWithObjects)
    names(result.externalClasses)
    let sites = result.dynamicSites.sorted {
        ($0.className, $0.methodName, $0.descriptor, $0.offset)
            < ($1.className, $1.methodName, $1.descriptor, $1.offset)
    }
    body.u32(UInt32(sites.count))
    for site in sites { body.dynamicSite(site) }
    let dead = result.deadInvokes.map {
        [$0.caller.className, $0.caller.name, $0.caller.descriptor, $0.owner, $0.name, $0.descriptor, $0.conversion]
    }.sorted { $0.lexicographicallyPrecedes($1) }
    body.u32(UInt32(dead.count))
    for invoke in dead { body.strings(invoke) }
    body.bool(result.findsResources)
    names(result.namedClasses)
    members(result.namedMembers)
    names(result.setterClasses)
    names(result.copiedThrowables)
    names(result.namedPlatformInterfaces)
    names(result.serviceProviders)
    names(result.classesOfJDK)
    body.bool(result.convertsCharsets)
    body.bool(result.findsOtherCharsets)
    names(result.classesOfExpressions)
    body.bool(result.makesProxies)
    names(result.proxiedPlatformInterfaces)
    body.bool(result.readsGenerics)
    methods(result.platformTargets)
    members(result.reflectedExternalMethods)
    var header = SummaryWriter()
    header.u32(UInt32(table.entries.count))
    for entry in table.entries { header.rawString(entry) }
    return header.bytes + body.bytes
}

/// `result.unresolvedReflection` is not kept: a build that infers reflection
/// keeps no result.
public func decodeReachabilityResult(_ bytes: [UInt8]) -> ReachabilityResult? {
    var reader = SummaryReader(bytes: bytes, start: 0, end: bytes.count)
    guard let count = reader.u32(), Int(count) <= reader.remaining / 4 else { return nil }
    var table: [String] = []
    table.reserveCapacity(Int(count))
    for _ in 0 ..< count {
        guard let entry = reader.rawString() else { return nil }
        table.append(entry)
    }
    reader.stringTable = table
    // A method is three strings of the table, and most are there many times.
    var known: [UInt64: MethodRef] = [:]
    func size() -> Int? {
        guard let count = reader.u32(), Int(count) <= reader.remaining else { return nil }
        return Int(count)
    }
    func method() -> MethodRef? {
        guard let first = reader.u32(), let second = reader.u32(), let third = reader.u32(),
            first < table.count, second < table.count, third < table.count
        else { return nil }
        // A table has fewer than 2^21 strings in any program that fits a cache.
        let key = UInt64(first) << 42 | UInt64(second) << 21 | UInt64(third)
        let small = table.count < 1 << 21
        if small, let ref = known[key] { return ref }
        let ref = MethodRef(className: table[Int(first)], name: table[Int(second)], descriptor: table[Int(third)])
        if small { known[key] = ref }
        return ref
    }
    func methods() -> Set<MethodRef>? {
        guard let count = size() else { return nil }
        var values = Set<MethodRef>(minimumCapacity: count)
        for _ in 0 ..< count {
            guard let value = method() else { return nil }
            values.insert(value)
        }
        return values
    }
    func names() -> Set<String>? { reader.strings().map(Set.init) }
    func members() -> [String: Set<String>]? {
        guard let count = size() else { return nil }
        var values: [String: Set<String>] = [:]
        for _ in 0 ..< count {
            guard let key = reader.string(), let value = names() else { return nil }
            values[key] = value
        }
        return values
    }
    /// A length and then that many bytes without the string table.
    func part<T>(_ read: (inout SummaryReader) -> T?) -> T? {
        guard let count = size() else { return nil }
        var inner = SummaryReader(bytes: bytes, start: reader.position, end: reader.position + count)
        reader.position += count
        return read(&inner)
    }

    var result = ReachabilityResult()
    guard let requirements = size() else { return nil }
    for _ in 0 ..< requirements {
        let requirement: ReflectionRequirement? = part { key in
            let target: ReflectionTarget
            switch key.u8() {
            case 0:
                guard let name = key.string() else { return nil }
                target = .type(name)
            case 1:
                guard let ref = key.methodRef() else { return nil }
                target = .method(ref)
            case 2:
                guard let owner = key.string(), let name = key.string(), let descriptor = key.string()
                else { return nil }
                target = .field(owner: owner, name: name, descriptor: descriptor)
            default: return nil
            }
            guard let raw = key.string(), let capability = ReflectionCapability(rawValue: raw) else { return nil }
            return ReflectionRequirement(target, capability)
        }
        guard let requirement, let origins = size() else { return nil }
        var values = Set<ReflectionOrigin>()
        for _ in 0 ..< origins {
            let origin: ReflectionOrigin? = part { value in
                guard let reason = value.string(), let hasMember = value.bool() else { return nil }
                var member: MethodRef?
                if hasMember {
                    guard let ref = value.methodRef() else { return nil }
                    member = ref
                }
                guard let hasParameter = value.bool(), let parameter = value.int(),
                    let property = value.optionalString(), let source = value.optionalString(),
                    let hasOffset = value.bool(), let offset = value.int()
                else { return nil }
                return ReflectionOrigin(
                    reason, member: member, parameter: hasParameter ? parameter : nil, property: property,
                    source: source, offset: hasOffset ? offset : nil)
            }
            guard let origin else { return nil }
            values.insert(origin)
        }
        result.reflection[requirement] = values
    }
    guard let reached = methods(), let found = size() else { return nil }
    result.methods = reached
    result.foundIn.reserveCapacity(found)
    for _ in 0 ..< found {
        guard let key = method(), let value = method() else { return nil }
        result.foundIn[key] = value
    }
    guard let classes = names(), let initialized = names(), let withObjects = names(), let external = names(),
        let siteCount = size()
    else { return nil }
    result.classes = classes
    result.initializedClasses = initialized
    result.classesWithObjects = withObjects
    result.externalClasses = external
    for _ in 0 ..< siteCount {
        guard let site = reader.dynamicSite() else { return nil }
        result.dynamicSites.insert(site)
    }
    guard let deadCount = size() else { return nil }
    for _ in 0 ..< deadCount {
        guard let parts = reader.strings(), parts.count == 7 else { return nil }
        result.deadInvokes.insert(DeadInvoke(
            caller: MethodRef(className: parts[0], name: parts[1], descriptor: parts[2]), owner: parts[3],
            name: parts[4], descriptor: parts[5], conversion: parts[6]))
    }
    guard let findsResources = reader.bool(), let namedClasses = names(), let namedMembers = members(),
        let setters = names(), let throwables = names(), let interfaces = names(), let providers = names(),
        let ofJDK = names(), let converts = reader.bool(), let otherCharsets = reader.bool(),
        let ofExpressions = names(), let proxies = reader.bool(), let proxied = names(),
        let generics = reader.bool(), let targets = methods(), let reflected = members(),
        reader.position == bytes.count
    else { return nil }
    result.findsResources = findsResources
    result.namedClasses = namedClasses
    result.namedMembers = namedMembers
    result.setterClasses = setters
    result.copiedThrowables = throwables
    result.namedPlatformInterfaces = interfaces
    result.serviceProviders = providers
    result.classesOfJDK = ofJDK
    result.convertsCharsets = converts
    result.findsOtherCharsets = otherCharsets
    result.classesOfExpressions = ofExpressions
    result.makesProxies = proxies
    result.proxiedPlatformInterfaces = proxied
    result.readsGenerics = generics
    result.platformTargets = targets
    result.reflectedExternalMethods = reflected
    return result
}

private func methodOrder(_ first: MethodRef, _ second: MethodRef) -> Bool {
    (first.className, first.name, first.descriptor) < (second.className, second.name, second.descriptor)
}
