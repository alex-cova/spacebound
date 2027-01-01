import Cache
import ClassFile
import Foundation

/// One invoke that the proof about constant formats, or the one about
/// constant regular expressions, says this closure never takes.
/// Reachability does not enqueue it. Codegen throws if it is taken.
/// Matching is the caller method plus the symbolic callee, not a bytecode offset.
public struct DeadInvoke: Hashable, Sendable {
    public let caller: MethodRef
    public let owner: String
    public let name: String
    public let descriptor: String
    /// Short name of the conversion, or of the part of a regular expression,
    /// used in the trap message.
    public let conversion: String

    public init(
        caller: MethodRef, owner: String, name: String, descriptor: String, conversion: String
    ) {
        self.caller = caller
        self.owner = owner
        self.name = name
        self.descriptor = descriptor
        self.conversion = conversion
    }
}

extension Set where Element == DeadInvoke {
    /// The trap label when this invoke is suppressed, otherwise nil.
    public func conversion(
        caller: MethodRef, owner: String, name: String, descriptor: String
    ) -> String? {
        first {
            $0.caller == caller && $0.owner == owner && $0.name == name && $0.descriptor == descriptor
        }?.conversion
    }
}

/// Which `Formatter` conversions a set of format strings can execute.
public struct FormatNeeds: Equatable, Sendable {
    public var string = false
    public var integer = false
    public var float = false
    public var character = false
    public var boolean = false
    public var hashCode = false
    public var text = false
    public var dateTime = false
    /// Uppercase flag on a conversion that reaches `print(String)`.
    /// `%X` and `%T` uppercase inside their own arms and do not set this.
    public var upper = false

    public init() {}

    public mutating func merge(_ other: FormatNeeds) {
        string = string || other.string
        integer = integer || other.integer
        float = float || other.float
        character = character || other.character
        boolean = boolean || other.boolean
        hashCode = hashCode || other.hashCode
        text = text || other.text
        dateTime = dateTime || other.dateTime
        upper = upper || other.upper
    }
}

/// Result of proving which `FormatSpecifier` arms a closure can take.
/// `.unknown` means the proof failed and every arm stays reachable.
public enum FormatSuppression: Equatable, Sendable {
    case unknown
    case suppress(Set<DeadInvoke>)
}

/// Parse a subset of `java.util.Formatter` syntax.
/// Returns nil for a trailing `%` or a conversion this proof does not model.
/// A string with no conversions is an empty `FormatNeeds`, not nil.
public func parseFormatNeeds(_ format: String) -> FormatNeeds? {
    var needs = FormatNeeds()
    let chars = Array(format)
    var i = 0
    while i < chars.count {
        if chars[i] != "%" {
            i += 1
            continue
        }
        i += 1
        if i >= chars.count { return nil }
        if chars[i] == "%" {
            needs.text = true
            i += 1
            continue
        }
        if chars[i] == "n" {
            needs.text = true
            i += 1
            continue
        }
        // `%[index$][flags][width][.precision]conversion`
        if isDigit(chars[i]) {
            let start = i
            while i < chars.count && isDigit(chars[i]) { i += 1 }
            if i < chars.count && chars[i] == "$" {
                i += 1
            } else {
                i = start
            }
        }
        if i >= chars.count { return nil }
        while i < chars.count && formatFlags.contains(chars[i]) { i += 1 }
        if i >= chars.count { return nil }
        while i < chars.count && isDigit(chars[i]) { i += 1 }
        if i >= chars.count { return nil }
        if chars[i] == "." {
            i += 1
            if i >= chars.count || !isDigit(chars[i]) { return nil }
            while i < chars.count && isDigit(chars[i]) { i += 1 }
        }
        if i >= chars.count { return nil }
        let conversion = chars[i]
        i += 1
        let lower = lowerASCII(conversion)
        let isUpper = isUpperASCII(conversion)
        switch lower {
        case "s":
            needs.string = true
            if isUpper { needs.upper = true }
        case "d", "o", "x":
            needs.integer = true
        case "e", "f", "g", "a":
            needs.float = true
        case "c":
            needs.character = true
            if isUpper { needs.upper = true }
        case "b":
            needs.boolean = true
            if isUpper { needs.upper = true }
        case "h":
            needs.hashCode = true
            if isUpper { needs.upper = true }
        case "t":
            // `%t` / `%T` consume one suffix. `T` uppercases inside the
            // date-time arm, which is reached because `dateTime` is set.
            needs.dateTime = true
            if i >= chars.count || !isLetter(chars[i]) { return nil }
            i += 1
        default:
            return nil
        }
    }
    return needs
}

/// Every optional `FormatSpecifier` arm present in `classes`, treated as dead.
/// The fixed point starts here so a format string that lives only inside
/// `printDateTime` or `printFloat` is not treated as live.
public func maximumFormatSuppression(classes: [String: ClassFile]) -> Set<DeadInvoke> {
    Set(optionalArms(classes: classes).map(\.invoke))
}

/// Constant format strings executed by `methods`, or nil when any format
/// argument is not a compile-time constant. An empty array means no format
/// call was seen. `entries` are methods that code outside of `methods` calls
/// too, so nothing is known about their arguments.
public func constantFormatStrings(
    methods: Set<MethodRef>, classes: [String: ClassFile], entries: Set<MethodRef> = [],
    cache: FormatCollectionCache? = nil, read: ReadCalls? = nil
) -> [String]? {
    // Most programs have a format string that is not a constant, or have only
    // constants. The few methods with a call of `format` tell. Whether a class
    // names a format method is a property of the class, not of the method.
    var namesFormatByClass: [String: Bool] = [:]
    func classNamesFormat(_ name: String) -> Bool {
        if let cached = namesFormatByClass[name] { return cached }
        let result = classes[name].map { cache?.classNamesFormat($0) ?? formatCalls.areNamed(by: $0) } ?? false
        namesFormatByClass[name] = result
        return result
    }
    let callers = methods.filter { classNamesFormat($0.className) }
    let direct = collectFormatUses(methods: callers, classes: classes, cache: cache)
    if direct.unknown { return nil }
    if let strings = constants(of: direct.sites) { return strings.sorted() }
    if direct.sites.contains(where: { $0.arg == .unknown }) { return nil }
    let collected = collectFormatUses(methods: methods, classes: classes, cache: cache)
    if collected.unknown { return nil }
    return resolveFormatStrings(
        sites: collected.sites, calls: collected.calls, entries: entries, classes: classes, read: read)?.sorted()
}

/// The strings of `sites`, or nil if one is not a constant in its method.
func constants(of sites: [FormatSite]) -> Set<String>? {
    var strings = Set<String>()
    for site in sites {
        guard case .constant(let string) = site.arg else { return nil }
        strings.insert(string)
    }
    return strings
}

/// Arms `methods` cannot take, given the constant format strings they execute.
/// A non-constant format string, or `FormatSpecifier.print` reached without
/// any visible format call, yields `.unknown` (no suppression).
public func formatSuppression(
    methods: Set<MethodRef>, classes: [String: ClassFile], entries: Set<MethodRef> = [],
    cache: FormatCollectionCache? = nil, read: ReadCalls? = nil
) -> FormatSuppression {
    guard let strings = constantFormatStrings(
        methods: methods, classes: classes, entries: entries, cache: cache, read: read)
    else { return .unknown }
    if strings.isEmpty { return reachesFormatPrint(methods) ? .unknown : .suppress([]) }
    var needs = FormatNeeds()
    for string in strings {
        guard let part = parseFormatNeeds(string) else { return .unknown }
        needs.merge(part)
    }
    let formattable = loadedClassImplementsFormattable(classes)
    var dead = Set<DeadInvoke>()
    for arm in optionalArms(classes: classes) {
        if !armIsLive(arm.kind, needs: needs, formattable: formattable) {
            dead.insert(arm.invoke)
        }
    }
    return .suppress(dead)
}

// MARK: - arms

private enum ArmKind: Sendable {
    case string
    case integer
    case float
    case character
    case boolean
    case hashCode
    case text
    case dateTime
    case upper
    case formattable
}

private struct OptionalArm {
    var invoke: DeadInvoke
    var kind: ArmKind
}

private let printObjectDescriptor = "(Ljava/util/Formatter;Ljava/lang/Object;Ljava/util/Locale;)V"
private let printStringDescriptor = "(Ljava/util/Formatter;Ljava/lang/String;Ljava/util/Locale;)V"
private let toUpperDescriptor = "(Ljava/lang/String;Ljava/util/Locale;)Ljava/lang/String;"
private let formatToDescriptor = "(Ljava/util/Formatter;III)V"
private let lineSeparatorDescriptor = "()Ljava/lang/String;"

private func isFormatSpecifierClass(_ name: String) -> Bool {
    name.hasSuffix("Formatter$FormatSpecifier")
}

/// Whether the invoke is one of an optional arm, not of a regular expression.
public func isFormatArm(_ invoke: DeadInvoke) -> Bool { isFormatSpecifierClass(invoke.caller.className) }

private func optionalArms(classes: [String: ClassFile]) -> [OptionalArm] {
    var arms: [OptionalArm] = []
    for (name, classFile) in classes where isFormatSpecifierClass(name) {
        for method in classFile.methods {
            guard let code = method.code else { continue }
            let caller = MethodRef(className: name, name: method.name, descriptor: method.descriptor)
            for insn in code.instructions {
                guard let target = invokeSymbol(classFile, insn) else { continue }
                guard let kind = armKind(caller: method, owner: name, target: target) else { continue }
                arms.append(OptionalArm(
                    invoke: DeadInvoke(
                        caller: caller, owner: target.owner, name: target.name,
                        descriptor: target.descriptor, conversion: kind.conversion),
                    kind: kind))
            }
        }
    }
    return arms
}

private func armKind(caller: MethodInfo, owner: String, target: InvokeSymbol) -> ArmKind? {
    if caller.name == "print", caller.descriptor == printObjectDescriptor {
        if target.owner == owner, target.descriptor == printObjectDescriptor {
            switch target.name {
            case "printDateTime": return .dateTime
            case "printFloat": return .float
            case "printInteger": return .integer
            case "printCharacter": return .character
            case "printBoolean": return .boolean
            case "printHashCode": return .hashCode
            case "printString": return .string
            default: return nil
            }
        }
        // `%%` prints the string "%". `%s` reaches `print(String)` from
        // `printString`, which is a different caller and stays live.
        if target.owner == owner, target.name == "print", target.descriptor == printStringDescriptor {
            return .text
        }
        if target.owner == "java/lang/System", target.name == "lineSeparator",
            target.descriptor == lineSeparatorDescriptor
        {
            return .text
        }
        return nil
    }
    if caller.name == "print", caller.descriptor == printStringDescriptor,
        target.owner == owner, target.name == "toUpperCaseWithLocale",
        target.descriptor == toUpperDescriptor
    {
        return .upper
    }
    if caller.name == "printString", caller.descriptor == printObjectDescriptor,
        target.owner == "java/util/Formattable", target.name == "formatTo",
        target.descriptor == formatToDescriptor
    {
        return .formattable
    }
    return nil
}

private func armIsLive(_ kind: ArmKind, needs: FormatNeeds, formattable: Bool) -> Bool {
    switch kind {
    case .string: return needs.string
    case .integer: return needs.integer
    case .float: return needs.float
    case .character: return needs.character
    case .boolean: return needs.boolean
    case .hashCode: return needs.hashCode
    case .text: return needs.text
    case .dateTime: return needs.dateTime
    case .upper: return needs.upper
    case .formattable: return needs.string && formattable
    }
}

extension ArmKind {
    fileprivate var conversion: String {
        switch self {
        case .string: return "string"
        case .integer: return "integer"
        case .float: return "float"
        case .character: return "character"
        case .boolean: return "boolean"
        case .hashCode: return "hash-code"
        case .text: return "text"
        case .dateTime: return "date-time"
        case .upper: return "uppercase"
        case .formattable: return "formattable"
        }
    }
}

public func reachesFormatPrint(_ methods: Set<MethodRef>) -> Bool {
    methods.contains {
        $0.name == "print" && $0.descriptor == printObjectDescriptor
            && isFormatSpecifierClass($0.className)
    }
}

private func loadedClassImplementsFormattable(_ classes: [String: ClassFile]) -> Bool {
    let hierarchy = ClassHierarchy(classes: classes)
    for name in classes.keys where name != "java/util/Formattable" {
        if hierarchy.allInterfaces(of: name).contains("java/util/Formattable") {
            return true
        }
    }
    return false
}

// MARK: - format calls

/// A call that takes a text whose constants matter.
struct FormatSpec {
    var owner: String
    var name: String
    var descriptor: String
    /// Index of the format string among the invoke's operands, receiver included.
    var operandIndex: Int
}

/// The calls that a proof is about.
struct TextCalls {
    var specs: [FormatSpec]
    /// The compiled method behind a call that the code generator makes itself,
    /// and what that method gets before the operands of the call.
    var compiled: @Sendable (_ callee: MethodRef) -> (method: MethodRef, before: [StackVal])?

    func spec(owner: String, name: String, descriptor: String) -> FormatSpec? {
        specs.first { $0.name == name && $0.owner == owner && $0.descriptor == descriptor }
    }

    /// Whether the constants of `classFile` name one of the calls.
    func areNamed(by classFile: ClassFile) -> Bool {
        let source = classFile.thisClass
        let names = Set(specs.map(\.name))
        return classFile.pool.allEntries(source: source).contains { _, entry in
            guard case .methodref(let owner, let nameAndType) = entry,
                let (name, descriptor) = try? classFile.pool.nameAndType(at: nameAndType, source: source),
                names.contains(name), let owner = try? classFile.pool.className(at: owner, source: source)
            else { return false }
            return spec(owner: owner, name: name, descriptor: descriptor) != nil
        }
    }
}

let formatCalls = TextCalls(specs: formatSpecs) { callee in
    // `String` has no body here. The code generator makes this call.
    guard callee.className == "java/lang/String", callee.name == "format" || callee.name == "formatted" else { return nil }
    let descriptor = "(Ljava/lang/String;[Ljava/lang/Object;)Ljava/util/Formatter;"
    let hasLocale = callee.descriptor.hasPrefix("(Ljava/util/Locale;")
    return (
        MethodRef(
            className: "java/util/Formatter", name: "format",
            descriptor: hasLocale ? "(Ljava/util/Locale;" + descriptor.dropFirst() : descriptor), [.other]
    )
}

private let formatSpecs: [FormatSpec] = [
    FormatSpec(
        owner: "java/lang/String", name: "format",
        descriptor: "(Ljava/lang/String;[Ljava/lang/Object;)Ljava/lang/String;",
        operandIndex: 0),
    FormatSpec(
        owner: "java/lang/String", name: "format",
        descriptor: "(Ljava/util/Locale;Ljava/lang/String;[Ljava/lang/Object;)Ljava/lang/String;",
        operandIndex: 1),
    FormatSpec(
        owner: "java/lang/String", name: "formatted",
        descriptor: "([Ljava/lang/Object;)Ljava/lang/String;",
        operandIndex: 0),
    FormatSpec(
        owner: "java/util/Formatter", name: "format",
        descriptor: "(Ljava/lang/String;[Ljava/lang/Object;)Ljava/util/Formatter;",
        operandIndex: 1),
    FormatSpec(
        owner: "java/util/Formatter", name: "format",
        descriptor: "(Ljava/util/Locale;Ljava/lang/String;[Ljava/lang/Object;)Ljava/util/Formatter;",
        operandIndex: 2),
]

enum StackVal: Sendable, Equatable {
    case constant(String)
    case number(Int)
    /// A class constant, with its name.
    case type(String)
    case param(Int)
    case other
}

enum FormatArg: Equatable, Sendable {
    case constant(String)
    case param(Int)
    case unknown
}

struct FormatSite: Equatable {
    var caller: MethodRef
    /// The name of the method that takes the text.
    var name: String
    var arg: FormatArg
}

struct RecordedCall: Equatable {
    var caller: MethodRef
    var callee: MethodRef
    var operands: [StackVal]
    var trusted: Bool
    /// True when the invoke passes a receiver. Static calls do not.
    var hasReceiver: Bool
}

/// Methods that the method references and lambdas of `insn` call, with
/// arguments that only the library knows.
private func handledMethods(_ insn: Instruction, _ classFile: ClassFile) -> [MethodRef] {
    let source = classFile.thisClass
    guard case .invokeDynamic(let index) = insn.operand,
        case .invokeDynamic(let bootstrap, _)? = try? classFile.pool.entry(at: index, source: source),
        classFile.bootstrapMethods.indices.contains(bootstrap)
    else { return [] }
    return classFile.bootstrapMethods[bootstrap].argumentIndices.compactMap { argument in
        guard case .methodHandle(_, let reference)? = try? classFile.pool.entry(at: argument, source: source),
            let entry = try? classFile.pool.entry(at: reference, source: source)
        else { return nil }
        switch entry {
        case .methodref(let owner, let nameAndType), .interfaceMethodref(let owner, let nameAndType):
            guard let owner = try? classFile.pool.className(at: owner, source: source),
                let (name, descriptor) = try? classFile.pool.nameAndType(at: nameAndType, source: source)
            else { return nil }
            return MethodRef(className: owner, name: name, descriptor: descriptor)
        default: return nil
        }
    }
}

struct FormatCollection: Equatable {
    var sites: [FormatSite]
    var calls: [RecordedCall]
    var unknown: Bool
}

/// Per-block stack values. Each block starts empty: a pop of a value that
/// arrived from a predecessor is `.other`. An `ldc` of a string in the block
/// stays a constant through `dup`, array stores, and other modeled ops.
/// An unmodeled opcode taints the rest of the block.
public final class FormatCollectionCache: @unchecked Sendable {
    private struct Key: Hashable {
        let className: String
        let name: String
        let descriptor: String
        let classDigest: String
    }
    private var collections: [Key: FormatCollection] = [:]
    private var names: [String: Bool] = [:]
    private let fileURL: URL?
    private var deltaNames: [String: Bool] = [:]
    private var deltaCollections: [Key: FormatCollection] = [:]
    private var pendingNames: [String: Bool] = [:]
    private var pendingCollections: [Key: FormatCollection] = [:]
    private var baseValid = false
    private var dirty = false

    public init() { fileURL = nil }

    init(fileURL: URL?) {
        self.fileURL = fileURL
        load()
    }

    func collection(for ref: MethodRef, classDigest: String) -> FormatCollection? {
        collections[Key(
            className: ref.className, name: ref.name, descriptor: ref.descriptor,
            classDigest: classDigest)]
    }
    func store(_ collection: FormatCollection, for ref: MethodRef, classDigest: String) {
        let key = Key(
            className: ref.className, name: ref.name, descriptor: ref.descriptor,
            classDigest: classDigest)
        collections[key] = collection
        pendingCollections[key] = collection
        dirty = true
    }
    fileprivate func classNamesFormat(_ classFile: ClassFile) -> Bool {
        guard let digest = classFile.sourceDigest else { return formatCalls.areNamed(by: classFile) }
        if let cached = names[digest] { return cached }
        let value = formatCalls.areNamed(by: classFile)
        names[digest] = value
        pendingNames[digest] = value
        dirty = true
        return value
    }

    private func decodeCollection(_ bytes: [UInt8], start: Int, end: Int) -> FormatCollection? {
        var payload = SummaryReader(bytes: bytes, start: start, end: end)
        guard let unknown = payload.bool(), let siteCount = payload.u32(),
            let siteCount = Int(exactly: siteCount)
        else { return nil }
        var sites: [FormatSite] = []
        for _ in 0 ..< siteCount {
            guard let caller = payload.methodRef(), let name = payload.string(), let kind = payload.u8() else { return nil }
            let arg: FormatArg
            switch kind {
            case 0:
                guard let text = payload.string() else { return nil }
                arg = .constant(text)
            case 1:
                guard let slot = payload.int() else { return nil }
                arg = .param(slot)
            case 2:
                arg = .unknown
            default:
                return nil
            }
            sites.append(FormatSite(caller: caller, name: name, arg: arg))
        }
        guard let callCount = payload.u32(), let callCount = Int(exactly: callCount) else { return nil }
        var calls: [RecordedCall] = []
        for _ in 0 ..< callCount {
            guard let caller = payload.methodRef(), let callee = payload.methodRef(),
                let operandCount = payload.u32(), let operandCount = Int(exactly: operandCount)
            else { return nil }
            var operands: [StackVal] = []
            for _ in 0 ..< operandCount {
                guard let kind = payload.u8() else { return nil }
                switch kind {
                case 0:
                    guard let text = payload.string() else { return nil }
                    operands.append(.constant(text))
                case 1:
                    guard let type = payload.string() else { return nil }
                    operands.append(.type(type))
                case 2:
                    guard let slot = payload.int() else { return nil }
                    operands.append(.param(slot))
                case 3:
                    operands.append(.other)
                case 4:
                    guard let number = payload.int() else { return nil }
                    operands.append(.number(number))
                default:
                    return nil
                }
            }
            guard let trusted = payload.bool(), let hasReceiver = payload.bool() else { return nil }
            calls.append(RecordedCall(
                caller: caller, callee: callee, operands: operands,
                trusted: trusted, hasReceiver: hasReceiver))
        }
        guard payload.position == end else { return nil }
        return FormatCollection(sites: sites, calls: calls, unknown: unknown)
    }

    private func encodeCollection(_ collection: FormatCollection) -> [UInt8] {
        var payload = SummaryWriter()
        payload.bool(collection.unknown)
        payload.u32(UInt32(collection.sites.count))
        for site in collection.sites {
            payload.methodRef(site.caller)
            payload.string(site.name)
            switch site.arg {
            case .constant(let text):
                payload.u8(0); payload.string(text)
            case .param(let slot):
                payload.u8(1); payload.int(slot)
            case .unknown:
                payload.u8(2)
            }
        }
        payload.u32(UInt32(collection.calls.count))
        for call in collection.calls {
            payload.methodRef(call.caller)
            payload.methodRef(call.callee)
            payload.u32(UInt32(call.operands.count))
            for operand in call.operands {
                switch operand {
                case .constant(let text):
                    payload.u8(0); payload.string(text)
                case .type(let type):
                    payload.u8(1); payload.string(type)
                case .param(let slot):
                    payload.u8(2); payload.int(slot)
                case .other:
                    payload.u8(3)
                case .number(let number):
                    payload.u8(4); payload.int(number)
                }
            }
            payload.bool(call.trusted)
            payload.bool(call.hasReceiver)
        }
        return payload.bytes
    }

    private func load() {
        guard let fileURL, let bytes = Sealed.bytes(of: fileURL) else { return }
        guard bytes.count >= 8, Array(bytes[0 ..< 4]) == Array("SBFF".utf8) else { return }
        var reader = SummaryReader(bytes: bytes, start: 4, end: bytes.count)
        guard let version = reader.u32(), version == 2,
            let namesCount = reader.u32(), let namesCount = Int(exactly: namesCount)
        else { return }
        var loadedNames: [String: Bool] = [:]
        for _ in 0 ..< namesCount {
            guard let digest = reader.string(), let value = reader.bool() else { return }
            loadedNames[digest] = value
        }
        guard let collectionCount = reader.u32(), let collectionCount = Int(exactly: collectionCount)
        else { return }
        var loaded: [Key: FormatCollection] = [:]
        for _ in 0 ..< collectionCount {
            guard let className = reader.string(), let name = reader.string(),
                let descriptor = reader.string(), let digest = reader.string(),
                let payloadLength = reader.u32(), let payloadLength = Int(exactly: payloadLength),
                payloadLength <= reader.remaining
            else { return }
            let payloadEnd = reader.position + payloadLength
            guard let collection = decodeCollection(bytes, start: reader.position, end: payloadEnd)
            else { return }
            reader.position = payloadEnd
            let key = Key(
                className: className, name: name, descriptor: descriptor, classDigest: digest)
            loaded[key] = collection
        }
        guard reader.position == bytes.count else { return }
        names = loadedNames
        collections = loaded
        baseValid = true
        dirty = false
        loadDelta()
    }

    private static let deltaMagic: [UInt8] = Array("SBFD".utf8)

    private func loadDelta() {
        guard let fileURL else { return }
        let deltaURL = fileURL.appendingPathExtension("delta")
        guard let bytes = Sealed.bytes(of: deltaURL) else { return }
        guard bytes.count >= 12, Array(bytes[0 ..< 4]) == Self.deltaMagic else { return }
        var reader = SummaryReader(bytes: bytes, start: 4, end: bytes.count)
        guard let version = reader.u32(), version == 2,
            let namesCount = reader.u32(), let namesCount = Int(exactly: namesCount),
            namesCount <= 1_000_000
        else { return }
        var loadedNames: [String: Bool] = [:]
        for _ in 0 ..< namesCount {
            guard let digest = reader.rawString(), let value = reader.bool() else { return }
            loadedNames[digest] = value
        }
        guard let collectionCount = reader.u32(), let collectionCount = Int(exactly: collectionCount),
            collectionCount <= 1_000_000
        else { return }
        var loaded: [Key: FormatCollection] = [:]
        for _ in 0 ..< collectionCount {
            guard let className = reader.rawString(), let name = reader.rawString(),
                let descriptor = reader.rawString(), let digest = reader.rawString(),
                let payloadLength = reader.u32(), let payloadLength = Int(exactly: payloadLength),
                payloadLength <= reader.remaining
            else { return }
            let payloadEnd = reader.position + payloadLength
            guard let collection = decodeCollection(bytes, start: reader.position, end: payloadEnd)
            else { return }
            reader.position = payloadEnd
            let key = Key(
                className: className, name: name, descriptor: descriptor, classDigest: digest)
            loaded[key] = collection
        }
        guard reader.position == bytes.count else { return }
        deltaNames = loadedNames
        deltaCollections = loaded
        for (digest, value) in loadedNames { names[digest] = value }
        for (key, value) in loaded { collections[key] = value }
    }

    private func encodeDelta(names: [String: Bool], collections: [Key: FormatCollection]) -> [UInt8] {
        var writer = SummaryWriter()
        writer.bytes = Self.deltaMagic
        writer.u32(2)
        let sortedNames = names.keys.sorted()
        writer.u32(UInt32(sortedNames.count))
        for digest in sortedNames {
            writer.rawString(digest)
            writer.bool(names[digest] ?? false)
        }
        let keys = collections.keys.sorted {
            ($0.className, $0.name, $0.descriptor, $0.classDigest)
                < ($1.className, $1.name, $1.descriptor, $1.classDigest)
        }
        writer.u32(UInt32(keys.count))
        for key in keys {
            guard let collection = collections[key] else { continue }
            let payload = encodeCollection(collection)
            writer.rawString(key.className)
            writer.rawString(key.name)
            writer.rawString(key.descriptor)
            writer.rawString(key.classDigest)
            writer.u32(UInt32(payload.count))
            writer.bytes.append(contentsOf: payload)
        }
        return writer.bytes
    }

    func saveIfDirty(to fileURL: URL) {
        guard dirty else { return }
        let deltaURL = fileURL.appendingPathExtension("delta")
        var updatedNames = deltaNames
        for (digest, value) in pendingNames { updatedNames[digest] = value }
        var updatedCollections = deltaCollections
        for (key, value) in pendingCollections { updatedCollections[key] = value }
        let deltaBytes = encodeDelta(names: updatedNames, collections: updatedCollections)
        let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let baseSize = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        let deltaLimit = min(1 << 20, max(64 << 10, baseSize / 4))
        if baseValid, !updatedNames.isEmpty || !updatedCollections.isEmpty,
            deltaBytes.count <= deltaLimit, updatedCollections.count <= 4096
        {
            do {
                try FileManager.default.createDirectory(
                    at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Sealed.seal(deltaBytes).write(to: deltaURL, options: .atomic)
                deltaNames = updatedNames
                deltaCollections = updatedCollections
                pendingNames = [:]
                pendingCollections = [:]
                dirty = false
                return
            } catch {
                // Fall through to a full atomic write if the delta cannot be saved.
            }
        }
        var writer = SummaryWriter()
        writer.bytes = Array("SBFF".utf8)
        writer.u32(2)
        let sortedNames = names.keys.sorted()
        writer.u32(UInt32(sortedNames.count))
        for digest in sortedNames {
            writer.string(digest)
            writer.bool(names[digest] ?? false)
        }
        let keys = collections.keys.sorted {
            ($0.className, $0.name, $0.descriptor, $0.classDigest)
                < ($1.className, $1.name, $1.descriptor, $1.classDigest)
        }
        writer.u32(UInt32(keys.count))
        for key in keys {
            guard let collection = collections[key] else { continue }
            let payload = encodeCollection(collection)
            writer.string(key.className)
            writer.string(key.name)
            writer.string(key.descriptor)
            writer.string(key.classDigest)
            writer.u32(UInt32(payload.count))
            writer.bytes.append(contentsOf: payload)
        }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Sealed.seal(writer.bytes).write(to: fileURL, options: .atomic)
            try? FileManager.default.removeItem(at: deltaURL)
            deltaNames = [:]
            deltaCollections = [:]
            pendingNames = [:]
            pendingCollections = [:]
            baseValid = true
            dirty = false
        } catch {
            // A failed cache write only makes the next build recompute.
        }
    }
}

private func collectFormatUsesForMethod(
    _ ref: MethodRef, classFile: ClassFile, method: MethodInfo, code: CodeAttribute, of textCalls: TextCalls
) -> FormatCollection {
    var sites: [FormatSite] = []
    var calls: [RecordedCall] = []
    var unknown = false
    let assigned = assignedLocalSlots(code.instructions)
    let parameters = referenceParameterSlots(method)
    let context = MethodContext(
        className: ref.className, methodName: ref.name, descriptor: ref.descriptor)
    let blocks = try? buildBasicBlocks(
        code.instructions, context: context, source: classFile.thisClass,
        handlerPCs: code.exceptionTable.map(\.handlerPC))
    guard let blocks else {
        if contains(textCalls, code.instructions, classFile: classFile) {
            unknown = true
        }
        return FormatCollection(sites: sites, calls: calls, unknown: unknown)
    }
    let instructions = code.instructions
    var cursor = 0
    for block in blocks {
        while cursor < instructions.count && instructions[cursor].offset < block.start {
            cursor += 1
        }
        var sim = BlockSim(parameters: parameters, assignedAnywhere: assigned)
        while cursor < instructions.count && instructions[cursor].offset < block.end {
            let insn = instructions[cursor]
            cursor += 1
            let outcome = sim.apply(insn, classFile: classFile)
            switch outcome {
            case .ok(let call):
                if insn.opcode == .invokedynamic {
                    for callee in handledMethods(insn, classFile) {
                        if textCalls.spec(
                            owner: callee.className, name: callee.name,
                            descriptor: callee.descriptor) != nil
                        {
                            sites.append(FormatSite(caller: ref, name: callee.name, arg: .unknown))
                        }
                        calls.append(RecordedCall(
                            caller: ref, callee: callee, operands: [], trusted: false,
                            hasReceiver: false))
                    }
                }
                if let call {
                    calls.append(RecordedCall(
                        caller: ref, callee: call.callee, operands: call.operands,
                        trusted: !sim.tainted, hasReceiver: call.hasReceiver))
                    if let (method, before) = textCalls.compiled(call.callee) {
                        calls.append(RecordedCall(
                            caller: ref, callee: method, operands: before + call.operands,
                            trusted: !sim.tainted, hasReceiver: !before.isEmpty))
                    }
                    if let spec = textCalls.spec(
                        owner: call.callee.className, name: call.callee.name,
                        descriptor: call.callee.descriptor)
                    {
                        sites.append(FormatSite(
                            caller: ref, name: spec.name,
                            arg: formatArgument(
                                operands: call.operands, index: spec.operandIndex,
                                tainted: sim.tainted)))
                    }
                }
            case .taint:
                sim.tainted = true
                if isInvokeOpcode(insn.opcode) { unknown = true }
            }
        }
    }
    return FormatCollection(sites: sites, calls: calls, unknown: unknown)
}

/// `cache` holds the calls of `formatCalls`, so no other proof may use it.
func collectFormatUses(
    methods: Set<MethodRef>, classes: [String: ClassFile], of textCalls: TextCalls = formatCalls,
    cache: FormatCollectionCache? = nil
) -> FormatCollection {
    var sites: [FormatSite] = []
    var calls: [RecordedCall] = []
    var unknown = false
    for ref in methods {
        guard let classFile = classes[ref.className],
            let method = classFile.methods.first(where: {
                $0.name == ref.name && $0.descriptor == ref.descriptor
            }),
            let code = method.code
        else { continue }
        let collection: FormatCollection
        if let cache, let digest = classFile.sourceDigest,
            let cached = cache.collection(for: ref, classDigest: digest)
        {
            collection = cached
        } else {
            collection = collectFormatUsesForMethod(ref, classFile: classFile, method: method, code: code, of: textCalls)
            if let cache, let digest = classFile.sourceDigest {
                cache.store(collection, for: ref, classDigest: digest)
            }
        }
        sites += collection.sites
        calls += collection.calls
        if collection.unknown { unknown = true }
    }
    return FormatCollection(sites: sites, calls: calls, unknown: unknown)
}

private func formatArgument(operands: [StackVal], index: Int, tainted: Bool) -> FormatArg {
    if tainted || index < 0 || index >= operands.count { return .unknown }
    switch operands[index] {
    case .constant(let string): return .constant(string)
    case .param(let slot): return .param(slot)
    case .number, .type, .other: return .unknown
    }
}

private enum ResolveResult {
    case constants(Set<String>)
    case unknown
}

/// The calls that the proofs about format and pattern strings looked for, by
/// the name and descriptor of the method called.
public final class ReadCalls {
    public var callees = Set<String>()
    public init() {}
}

/// Whether one more call of `callee` can change what those proofs find, if they
/// looked for the calls of `read`. Their answers go by the sites, which are the
/// calls of the methods that take a string, and by these.
func callCanMatter(_ callee: MethodRef, read: Set<String>) -> Bool {
    // `patternNeeds` reads the flags of every one.
    if callee == compileWithFlags { return true }
    if read.contains(callee.name + callee.descriptor) { return true }
    // With a string to follow, a call by reflection opens every method.
    let reflective = ["java/lang/reflect/Method.invoke", "java/lang/reflect/Constructor.newInstance"]
    return !read.isEmpty && reflective.contains(callee.className + "." + callee.name)
}

/// The strings that reach `sites`. A call with a receiver counts for every
/// method with the same name and descriptor, whatever its class, because it
/// can reach an override. Constructors and static methods have none.
func resolveFormatStrings(
    sites: [FormatSite], calls: [RecordedCall], entries: Set<MethodRef>, classes: [String: ClassFile],
    read: ReadCalls? = nil
) -> [String]? {
    let hierarchy = ClassHierarchy(classes: classes)
    var memo: [String: ResolveResult] = [:]
    let callsOfName = Dictionary(grouping: calls) { $0.callee.name + $0.callee.descriptor }
    // Reflection can call every method and constructor of the program. The JDK
    // passes a format to none of them by itself.
    func isJDK(_ method: MethodRef) -> Bool {
        ["java/", "jdk/", "sun/"].contains { method.className.hasPrefix($0) }
    }
    let reflects = calls.contains {
        let name = $0.callee.className + "." + $0.callee.name
        return (name == "java/lang/reflect/Method.invoke" || name == "java/lang/reflect/Constructor.newInstance")
            && !isJDK($0.caller)
    }
    func isOpen(_ method: MethodRef) -> Bool {
        entries.contains(method) || (reflects && !isJDK(method))
    }
    var visiting = Set<String>()

    func passed(to callee: MethodRef, slot: Int) -> ResolveResult {
        let key = "\(callee.className) \(callee.name)\(callee.descriptor) #\(slot)"
        if let hit = memo[key] { return hit }
        if visiting.contains(key) { return .unknown }
        visiting.insert(key)
        defer { visiting.remove(key) }
        read?.callees.insert(callee.name + callee.descriptor)
        let matches = (callsOfName[callee.name + callee.descriptor] ?? []).filter {
            if $0.callee.className == callee.className { return true }
            if callee.name == "<init>" { return false }
            return $0.hasReceiver || !$0.trusted
                || hierarchy.superclassChain(of: $0.callee.className).contains(callee.className)
        }
        if matches.isEmpty || isOpen(callee) {
            memo[key] = .unknown
            return .unknown
        }
        let hasReceiver = matches[0].hasReceiver
        if matches.contains(where: { $0.hasReceiver != hasReceiver }) {
            memo[key] = .unknown
            return .unknown
        }
        var acc = Set<String>()
        for call in matches {
            guard call.trusted,
                let index = operandIndex(
                    ofLocalSlot: slot, hasReceiver: hasReceiver, descriptor: callee.descriptor),
                index >= 0, index < call.operands.count
            else {
                memo[key] = .unknown
                return .unknown
            }
            switch call.operands[index] {
            case .number, .type, .other:
                memo[key] = .unknown
                return .unknown
            case .constant(let string):
                acc.insert(string)
            case .param(let callerSlot):
                switch passed(to: call.caller, slot: callerSlot) {
                case .unknown:
                    memo[key] = .unknown
                    return .unknown
                case .constants(let more):
                    acc.formUnion(more)
                }
            }
        }
        let result = ResolveResult.constants(acc)
        memo[key] = result
        return result
    }

    var all = Set<String>()
    for site in sites {
        switch site.arg {
        case .unknown:
            return nil
        case .constant(let string):
            all.insert(string)
        case .param(let slot):
            switch passed(to: site.caller, slot: slot) {
            case .unknown:
                return nil
            case .constants(let more):
                all.formUnion(more)
            }
        }
    }
    return Array(all)
}

/// Operand index of an incoming local. Instance calls put the receiver at index 0
/// and local 0. Each category-2 parameter occupies two operand slots, matching
/// the JVM operand stack rather than the runtime's single i64 slot.
private func operandIndex(ofLocalSlot slot: Int, hasReceiver: Bool, descriptor: String) -> Int? {
    guard let parsed = try? parseMethodDescriptor(descriptor) else { return nil }
    var local = 0
    var operand = 0
    if hasReceiver {
        if slot == 0 { return 0 }
        local = 1
        operand = 1
    }
    for param in parsed.parameters {
        if local == slot { return operand }
        let slots = param.isCategory2 ? 2 : 1
        local += slots
        operand += slots
    }
    return nil
}

// MARK: - block simulator

struct InvokeSymbol {
    var owner: String
    var name: String
    var descriptor: String
    var hasReceiver: Bool
}

private struct AppliedCall {
    var callee: MethodRef
    var operands: [StackVal]
    var hasReceiver: Bool
}

private enum ApplyOutcome {
    case ok(AppliedCall?)
    case taint
}

private struct BlockSim {
    var stack: [StackVal] = []
    var tainted = false
    var blockLocals: [Int: StackVal] = [:]
    let parameters: Set<Int>
    let assignedAnywhere: Set<Int>

    mutating func apply(_ insn: Instruction, classFile: ClassFile) -> ApplyOutcome {
        switch insn.opcode {
        case .nop:
            return .ok(nil)
        case .aconstNull, .fconst0, .fconst1, .fconst2:
            push(.other)
            return .ok(nil)
        case .iconstM1, .iconst0, .iconst1, .iconst2, .iconst3, .iconst4, .iconst5, .bipush, .sipush:
            push(intConstant(insn).map { .number($0) } ?? .other)
            return .ok(nil)
        case .lconst0, .lconst1, .dconst0, .dconst1:
            push(.other)
            push(.other)
            return .ok(nil)
        case .ldc, .ldcW, .ldc2W:
            guard case .constantPool(let index) = insn.operand else { return .taint }
            switch ldcValue(classFile, index: index) {
            case .one(let value):
                push(value)
                return .ok(nil)
            case .two:
                push(.other)
                push(.other)
                return .ok(nil)
            case nil:
                return .taint
            }
        case .iload, .iload0, .iload1, .iload2, .iload3, .fload, .fload0, .fload1, .fload2, .fload3:
            push(.other)
            return .ok(nil)
        case .lload, .lload0, .lload1, .lload2, .lload3, .dload, .dload0, .dload1, .dload2, .dload3:
            push(.other)
            push(.other)
            return .ok(nil)
        case .aload, .aload0, .aload1, .aload2, .aload3:
            guard let slot = localIndex(insn) else { return .taint }
            push(loadReference(slot))
            return .ok(nil)
        case .istore, .istore0, .istore1, .istore2, .istore3,
            .fstore, .fstore0, .fstore1, .fstore2, .fstore3:
            _ = pop()
            if let slot = localIndex(insn) { blockLocals[slot] = .other }
            return .ok(nil)
        case .lstore, .lstore0, .lstore1, .lstore2, .lstore3,
            .dstore, .dstore0, .dstore1, .dstore2, .dstore3:
            _ = pop()
            _ = pop()
            if let slot = localIndex(insn) {
                blockLocals[slot] = .other
                blockLocals[slot + 1] = .other
            }
            return .ok(nil)
        case .astore, .astore0, .astore1, .astore2, .astore3:
            let value = pop()
            if let slot = localIndex(insn) { blockLocals[slot] = value }
            return .ok(nil)
        case .pop:
            _ = pop()
            return .ok(nil)
        case .pop2:
            _ = pop()
            _ = pop()
            return .ok(nil)
        case .dup:
            let a = pop()
            push(a)
            push(a)
            return .ok(nil)
        case .dupX1:
            let a = pop()
            let b = pop()
            push(a)
            push(b)
            push(a)
            return .ok(nil)
        case .dupX2:
            let a = pop()
            let b = pop()
            let c = pop()
            push(a)
            push(c)
            push(b)
            push(a)
            return .ok(nil)
        case .dup2:
            let a = pop()
            let b = pop()
            push(b)
            push(a)
            push(b)
            push(a)
            return .ok(nil)
        case .dup2X1:
            let a = pop()
            let b = pop()
            let c = pop()
            push(b)
            push(a)
            push(c)
            push(b)
            push(a)
            return .ok(nil)
        case .dup2X2:
            let a = pop()
            let b = pop()
            let c = pop()
            let d = pop()
            push(b)
            push(a)
            push(d)
            push(c)
            push(b)
            push(a)
            return .ok(nil)
        case .swap:
            let a = pop()
            let b = pop()
            push(a)
            push(b)
            return .ok(nil)
        case .iadd, .isub, .imul, .idiv, .irem, .iand, .ior, .ixor, .ishl, .ishr, .iushr,
            .fadd, .fsub, .fmul, .fdiv, .frem:
            _ = pop()
            _ = pop()
            push(.other)
            return .ok(nil)
        case .ladd, .lsub, .lmul, .ldiv, .lrem, .land, .lor, .lxor,
            .dadd, .dsub, .dmul, .ddiv, .drem:
            _ = pop(); _ = pop(); _ = pop(); _ = pop()
            push(.other)
            push(.other)
            return .ok(nil)
        case .lshl, .lshr, .lushr:
            // long shift takes the long plus one int.
            _ = pop(); _ = pop(); _ = pop()
            push(.other)
            push(.other)
            return .ok(nil)
        case .ineg, .fneg:
            _ = pop()
            push(.other)
            return .ok(nil)
        case .lneg, .dneg:
            _ = pop()
            _ = pop()
            push(.other)
            push(.other)
            return .ok(nil)
        case .iinc:
            if let slot = localIndex(insn) { blockLocals[slot] = .other }
            return .ok(nil)
        case .i2l, .i2d, .f2l, .f2d:
            _ = pop()
            push(.other)
            push(.other)
            return .ok(nil)
        case .l2i, .l2f, .d2i, .d2f:
            _ = pop()
            _ = pop()
            push(.other)
            return .ok(nil)
        case .i2f, .i2b, .i2c, .i2s, .f2i, .l2d, .d2l:
            // One category-1 stays one slot. long↔double stays two slots.
            if insn.opcode == .l2d || insn.opcode == .d2l {
                _ = pop()
                _ = pop()
                push(.other)
                push(.other)
            } else {
                _ = pop()
                push(.other)
            }
            return .ok(nil)
        case .lcmp, .dcmpl, .dcmpg:
            _ = pop(); _ = pop(); _ = pop(); _ = pop()
            push(.other)
            return .ok(nil)
        case .fcmpl, .fcmpg:
            _ = pop()
            _ = pop()
            push(.other)
            return .ok(nil)
        case .iaload, .faload, .aaload, .baload, .caload, .saload:
            _ = pop()
            _ = pop()
            push(.other)
            return .ok(nil)
        case .laload, .daload:
            _ = pop()
            _ = pop()
            push(.other)
            push(.other)
            return .ok(nil)
        case .iastore, .fastore, .aastore, .bastore, .castore, .sastore:
            _ = pop(); _ = pop(); _ = pop()
            return .ok(nil)
        case .lastore, .dastore:
            _ = pop(); _ = pop(); _ = pop(); _ = pop()
            return .ok(nil)
        case .new_:
            push(.other)
            return .ok(nil)
        case .newarray, .anewarray, .arraylength:
            _ = pop()
            push(.other)
            return .ok(nil)
        case .multianewarray:
            guard case .multiArray(_, let dimensions) = insn.operand else { return .taint }
            for _ in 0 ..< dimensions { _ = pop() }
            push(.other)
            return .ok(nil)
        case .checkcast:
            let value = pop()
            push(value)
            return .ok(nil)
        case .instanceof:
            _ = pop()
            push(.other)
            return .ok(nil)
        case .monitorenter, .monitorexit:
            _ = pop()
            return .ok(nil)
        case .getstatic, .putstatic, .getfield, .putfield:
            guard case .constantPool(let index) = insn.operand,
                let slots = fieldSlots(classFile, index: index)
            else { return .taint }
            switch insn.opcode {
            case .getstatic:
                for _ in 0 ..< slots { push(.other) }
            case .putstatic:
                for _ in 0 ..< slots { _ = pop() }
            case .getfield:
                _ = pop()
                for _ in 0 ..< slots { push(.other) }
            default:
                _ = pop()
                for _ in 0 ..< slots { _ = pop() }
            }
            return .ok(nil)
        case .invokestatic, .invokevirtual, .invokespecial, .invokeinterface, .invokedynamic:
            guard let symbol = invokeSymbol(classFile, insn),
                let effect = invokeEffect(symbol)
            else { return .taint }
            var topFirst: [StackVal] = []
            topFirst.reserveCapacity(effect.pop)
            for _ in 0 ..< effect.pop { topFirst.append(pop()) }
            let operands = Array(topFirst.reversed())
            if symbol.owner == "java/lang/Class", symbol.name == "forName", case .constant(let name)? = operands.first,
                !name.hasPrefix("[")
            {
                push(.type(name.replacingOccurrences(of: ".", with: "/")))
            } else {
                for _ in 0 ..< effect.push { push(.other) }
            }
            if insn.opcode == .invokedynamic { return .ok(nil) }
            let callee = MethodRef(
                className: symbol.owner, name: symbol.name, descriptor: symbol.descriptor)
            return .ok(AppliedCall(
                callee: callee, operands: operands, hasReceiver: symbol.hasReceiver))
        case .ifeq, .ifne, .iflt, .ifge, .ifgt, .ifle,
            .ifIcmpeq, .ifIcmpne, .ifIcmplt, .ifIcmpge, .ifIcmpgt, .ifIcmple,
            .ifAcmpeq, .ifAcmpne, .ifnull, .ifnonnull, .goto_, .gotoW,
            .tableswitch, .lookupswitch,
            .ireturn, .lreturn, .freturn, .dreturn, .areturn, .return_, .athrow:
            return .ok(nil)
        case .jsr, .ret, .jsrW, .wide:
            return .taint
        }
    }

    mutating func push(_ value: StackVal) {
        stack.append(value)
    }

    mutating func pop() -> StackVal {
        if stack.isEmpty { return .other }
        return stack.removeLast()
    }

    func loadReference(_ slot: Int) -> StackVal {
        if let stored = blockLocals[slot] { return stored }
        if assignedAnywhere.contains(slot) { return .other }
        if parameters.contains(slot) { return .param(slot) }
        return .other
    }
}

/// The number that `iconst`, `bipush` or `sipush` pushes.
private func intConstant(_ insn: Instruction) -> Int? {
    if case .immediate(let value) = insn.operand { return Int(value) }
    let first = Int(Opcode.iconst0.rawValue)
    let number = Int(insn.opcode.rawValue) - first
    return (-1...5).contains(number) ? number : nil
}

enum LdcValue {
    case one(StackVal)
    case two
}

func ldcValue(_ classFile: ClassFile, index: Int) -> LdcValue? {
    guard let entry = try? classFile.pool.entry(at: index, source: classFile.thisClass) else {
        return nil
    }
    switch entry {
    case .string(let stringIndex):
        guard let value = try? classFile.pool.utf8(at: stringIndex, source: classFile.thisClass) else {
            return nil
        }
        return .one(.constant(value))
    case .class(let nameIndex):
        let name = try? classFile.pool.utf8(at: nameIndex, source: classFile.thisClass)
        return .one(name.map { .type($0) } ?? .other)
    case .integer(let value):
        return .one(.number(Int(value)))
    case .float, .methodHandle, .methodType:
        return .one(.other)
    case .long, .double:
        return .two
    default:
        return nil
    }
}

func fieldSlots(_ classFile: ClassFile, index: Int) -> Int? {
    guard let entry = try? classFile.pool.entry(at: index, source: classFile.thisClass),
        case .fieldref(_, let nat) = entry,
        let (_, descriptor) = try? classFile.pool.nameAndType(at: nat, source: classFile.thisClass),
        let type = try? parseFieldDescriptor(descriptor)
    else { return nil }
    return type.isCategory2 ? 2 : 1
}

func invokeSymbol(_ classFile: ClassFile, _ insn: Instruction) -> InvokeSymbol? {
    let index: Int
    let hasReceiver: Bool
    switch (insn.opcode, insn.operand) {
    case (.invokestatic, .constantPool(let poolIndex)):
        index = poolIndex
        hasReceiver = false
    case (.invokevirtual, .constantPool(let poolIndex)),
        (.invokespecial, .constantPool(let poolIndex)):
        index = poolIndex
        hasReceiver = true
    case (.invokeinterface, .invokeInterface(let poolIndex, _)):
        index = poolIndex
        hasReceiver = true
    case (.invokedynamic, .invokeDynamic(let poolIndex)):
        guard let entry = try? classFile.pool.entry(at: poolIndex, source: classFile.thisClass),
            case .invokeDynamic(_, let nat) = entry,
            let (name, descriptor) = try? classFile.pool.nameAndType(
                at: nat, source: classFile.thisClass)
        else { return nil }
        return InvokeSymbol(owner: "", name: name, descriptor: descriptor, hasReceiver: false)
    default:
        return nil
    }
    guard let entry = try? classFile.pool.entry(at: index, source: classFile.thisClass) else {
        return nil
    }
    let ownerIndex: Int
    let nat: Int
    switch entry {
    case .methodref(let owner, let nameAndType), .interfaceMethodref(let owner, let nameAndType):
        ownerIndex = owner
        nat = nameAndType
    default:
        return nil
    }
    guard let owner = try? classFile.pool.className(at: ownerIndex, source: classFile.thisClass),
        let (name, descriptor) = try? classFile.pool.nameAndType(at: nat, source: classFile.thisClass)
    else { return nil }
    return InvokeSymbol(owner: owner, name: name, descriptor: descriptor, hasReceiver: hasReceiver)
}

func invokeEffect(_ symbol: InvokeSymbol) -> (pop: Int, push: Int)? {
    guard let parsed = try? parseMethodDescriptor(symbol.descriptor) else { return nil }
    var pop = symbol.hasReceiver ? 1 : 0
    for param in parsed.parameters {
        pop += param.isCategory2 ? 2 : 1
    }
    let push: Int
    if let returns = parsed.returns {
        push = returns.isCategory2 ? 2 : 1
    } else {
        push = 0
    }
    return (pop, push)
}

func localIndex(_ insn: Instruction) -> Int? {
    if case .localSlot(let slot) = insn.operand { return slot }
    if case .increment(let slot, _) = insn.operand { return slot }
    // iload_0 through astore_3 encode the slot in the opcode. The
    // disassembler leaves their operand empty.
    switch insn.opcode {
    case .iload0, .lload0, .fload0, .dload0, .aload0,
        .istore0, .lstore0, .fstore0, .dstore0, .astore0:
        return 0
    case .iload1, .lload1, .fload1, .dload1, .aload1,
        .istore1, .lstore1, .fstore1, .dstore1, .astore1:
        return 1
    case .iload2, .lload2, .fload2, .dload2, .aload2,
        .istore2, .lstore2, .fstore2, .dstore2, .astore2:
        return 2
    case .iload3, .lload3, .fload3, .dload3, .aload3,
        .istore3, .lstore3, .fstore3, .dstore3, .astore3:
        return 3
    default:
        return nil
    }
}

func assignedLocalSlots(_ instructions: [Instruction]) -> Set<Int> {
    var slots = Set<Int>()
    for insn in instructions {
        switch insn.opcode {
        case .istore, .istore0, .istore1, .istore2, .istore3,
            .fstore, .fstore0, .fstore1, .fstore2, .fstore3,
            .astore, .astore0, .astore1, .astore2, .astore3, .iinc:
            if let slot = localIndex(insn) { slots.insert(slot) }
        case .lstore, .lstore0, .lstore1, .lstore2, .lstore3,
            .dstore, .dstore0, .dstore1, .dstore2, .dstore3:
            if let slot = localIndex(insn) {
                slots.insert(slot)
                slots.insert(slot + 1)
            }
        default:
            break
        }
    }
    return slots
}

func referenceParameterSlots(_ method: MethodInfo) -> Set<Int> {
    guard let parsed = try? parseMethodDescriptor(method.descriptor) else { return [] }
    let isStatic = method.accessFlags & 0x0008 != 0
    var index = isStatic ? 0 : 1
    var slots = Set<Int>()
    for param in parsed.parameters {
        if param.isReference { slots.insert(index) }
        index += param.isCategory2 ? 2 : 1
    }
    return slots
}

private func isInvokeOpcode(_ opcode: Opcode) -> Bool {
    switch opcode {
    case .invokestatic, .invokevirtual, .invokespecial, .invokeinterface, .invokedynamic:
        return true
    default:
        return false
    }
}

private func contains(_ textCalls: TextCalls, _ instructions: [Instruction], classFile: ClassFile) -> Bool {
    for insn in instructions {
        guard let symbol = invokeSymbol(classFile, insn) else { continue }
        if textCalls.spec(owner: symbol.owner, name: symbol.name, descriptor: symbol.descriptor) != nil {
            return true
        }
    }
    return false
}

// MARK: - characters

private let formatFlags: Set<Character> = ["-", "#", "+", " ", "0", ",", "(", "<"]

private func isDigit(_ character: Character) -> Bool {
    character >= "0" && character <= "9"
}

private func isLetter(_ character: Character) -> Bool {
    (character >= "a" && character <= "z") || (character >= "A" && character <= "Z")
}

private func isUpperASCII(_ character: Character) -> Bool {
    character >= "A" && character <= "Z"
}

private func lowerASCII(_ character: Character) -> Character {
    guard isUpperASCII(character), let scalar = character.unicodeScalars.first else { return character }
    return Character(UnicodeScalar(scalar.value + 32)!)
}

// MARK: - members found by name

/// Methods that find methods or constructors of a class.
private let memberLookups: [String: Set<String>] = [
    "java/lang/Class": [
        "getMethod", "getDeclaredMethod", "getConstructor", "getDeclaredConstructor", "getMethods",
        "getDeclaredMethods", "getConstructors", "getDeclaredConstructors",
    ],
    "java/lang/invoke/MethodHandles$Lookup": ["findVirtual", "findStatic", "findSpecial", "findConstructor"],
]

func isMemberLookup(owner: String, name: String) -> Bool {
    memberLookups[owner]?.contains(name) == true
}

/// What the call at `offset` gets, as far as the instructions of the same block
/// say.
private func operands(ofCallAt offset: Int, in method: MethodInfo, of classFile: ClassFile) -> AppliedCall? {
    guard let code = method.code,
        let blocks = try? buildBasicBlocks(
            code.instructions,
            context: MethodContext(
                className: classFile.thisClass, methodName: method.name, descriptor: method.descriptor),
            source: classFile.thisClass, handlerPCs: code.exceptionTable.map(\.handlerPC)),
        let block = blocks.first(where: { $0.start <= offset && offset < $0.end })
    else { return nil }
    var sim = BlockSim(
        parameters: referenceParameterSlots(method), assignedAnywhere: assignedLocalSlots(code.instructions))
    for insn in code.instructions where insn.offset >= block.start && insn.offset <= offset {
        guard case .ok(let call) = sim.apply(insn, classFile: classFile) else { return nil }
        if insn.offset == offset { return call }
    }
    return nil
}

/// The methods that the runtime calls to convert strings and to find charsets
/// that are not in java.base, for `spacebound_register_charsets`.
public enum StringCharsets {
    public static let methods = [
        ("java/lang/StringCharsets", "encode", "(Ljava/lang/String;Ljava/lang/Object;)[B"),
        ("java/lang/StringCharsets", "decode", "([BIILjava/lang/Object;)Ljava/lang/String;"),
    ].map { MethodRef(className: $0.0, name: $0.1, descriptor: $0.2) }

    /// The one that looks for a charset that `java.base` doesn't have.
    public static let finder = MethodRef(
        className: "java/nio/charset/OtherCharsets", name: "find",
        descriptor: "(Ljava/lang/String;)Ljava/nio/charset/Charset;")
}

/// Whether this method of the JDK looks for a charset by its name.
func takesCharsetName(owner: String, name: String, descriptor: String) -> Bool {
    switch owner {
    case "java/nio/charset/Charset": return ["forName", "isSupported", "availableCharsets"].contains(name)
    case "java/lang/String":
        return name == "getBytes" && descriptor.hasPrefix("(Ljava/lang/String;)")
            || name == "<init>" && descriptor.hasPrefix("([B") && descriptor.hasSuffix("Ljava/lang/String;)V")
    case "java/io/InputStreamReader", "java/io/OutputStreamWriter", "java/io/PrintStream", "java/io/PrintWriter",
        "java/util/Scanner", "java/util/Formatter":
        // The first parameter can be the name of a file.
        return name == "<init>" && descriptor.dropFirst(2).contains("Ljava/lang/String;")
    case "java/io/ByteArrayOutputStream": return name == "toString" && descriptor.hasPrefix("(Ljava/lang/String;)")
    case "java/net/URLEncoder", "java/net/URLDecoder":
        return descriptor.hasPrefix("(Ljava/lang/String;Ljava/lang/String;)")
    case "java/nio/channels/Channels":
        return ["newReader", "newWriter"].contains(name) && descriptor.contains("Ljava/lang/String;")
    default: return false
    }
}

/// The last argument of a call, in lower case, if it is a constant. That is the
/// name of the charset for the methods of `takesCharsetName`.
func constantCharsetName(byCallAt offset: Int, in method: MethodInfo, of classFile: ClassFile) -> String? {
    guard case .constant(let name)? = operands(ofCallAt: offset, in: method, of: classFile)?.operands.last else {
        return nil
    }
    return name.lowercased()
}

/// The names of the charsets that every program has.
let standardCharsetNames: Set<String> = [
    "utf-8", "utf8", "us-ascii", "ascii", "iso-8859-1", "iso8859_1", "latin1", "utf-16", "utf-16be", "utf-16le",
]

/// The keys of a `sun.util.PreHashedMap` that the JDK generates: each entry
/// stores its key at index 0 of an array.
func preHashedKeys(of table: ClassFile) -> Set<String> {
    var keys = Set<String>()
    for method in table.methods {
        guard let code = method.code else { continue }
        for (first, second) in zip(code.instructions, code.instructions.dropFirst())
        where first.opcode == .iconst0 {
            guard case .constantPool(let index) = second.operand,
                case .string(let text)? = try? table.pool.entry(at: index, source: table.thisClass),
                let key = try? table.pool.utf8(at: text, source: table.thisClass)
            else { continue }
            keys.insert(key)
        }
    }
    return keys
}

/// What the call at `offset` finds, if a constant of the same block says in
/// which class. The program can then call it, so its code has to be there.
func membersFound(by offset: Int, in method: MethodInfo, of classFile: ClassFile) -> ReachabilityHint? {
    guard let call = operands(ofCallAt: offset, in: method, of: classFile) else { return nil }
    // A lookup takes the class after itself.
    var operands = call.operands[...]
    if call.callee.className != "java/lang/Class" { operands = operands.dropFirst() }
    guard case .type(let type)? = operands.popFirst(), !type.hasPrefix("[") else { return nil }
    var hint = ReachabilityHint(type: type)
    switch call.callee.name {
    case "getConstructor", "getDeclaredConstructor", "findConstructor", "getDeclaredConstructors":
        hint.allConstructors = true
    case "getConstructors": hint.publicConstructors = true
    case "getDeclaredMethods": hint.allMethods = true
    case "getMethods": hint.publicMethods = true
    default:
        if case .constant(let name)? = operands.first {
            hint.methods = [ReachabilityHint.Method(name: name, parameters: nil)]
        } else if !isPlatformClassName(type) {
            // The name can be that of any method.
            hint.allMethods = true
            hint.publicMethods = true
        } else {
            return nil
        }
    }
    return hint
}

/// Whether this method of the JDK keeps the classes that it gets, to make an
/// object of each by reflection later.
func makesObjectsOfClasses(owner: String, name: String) -> Bool {
    owner == "jdk/internal/net/http/HttpClientImpl" && name == "addFilter" || owner == "com/sun/beans/WeakCache" && name == "put"
}

/// The constant classes that the call at `offset` gets.
func classesPassed(byCallAt offset: Int, in method: MethodInfo, of classFile: ClassFile) -> [String] {
    (operands(ofCallAt: offset, in: method, of: classFile)?.operands ?? []).compactMap {
        if case .type(let type) = $0 { return type }
        return nil
    }
}

/// The constant name of the method that the call at `offset` looks for, if it
/// says nothing about the class. That can be the one of any object, as in
/// `object.getClass().getMethod("close")`.
func methodNameFound(by offset: Int, in method: MethodInfo, of classFile: ClassFile) -> PassedName? {
    guard let call = operands(ofCallAt: offset, in: method, of: classFile),
        ["getMethod", "getDeclaredMethod", "findVirtual", "findStatic"].contains(call.callee.name)
    else { return nil }
    let operands = call.operands.dropFirst(call.callee.className == "java/lang/Class" ? 0 : 1)
    if case .type? = operands.first { return nil }
    return operands.dropFirst().first.flatMap { PassedName($0) }
}

/// A name that a call gets: a constant, or what the caller gets in this slot.
enum PassedName {
    case constant(String)
    case argument(Int)

    fileprivate init?(_ value: StackVal) {
        switch value {
        case .constant(let name): self = .constant(name)
        case .param(let slot): self = .argument(slot)
        default: return nil
        }
    }
}

/// The name that the call at `offset` passes in this slot of the method.
func namePassed(byCallAt offset: Int, slot: Int, in method: MethodInfo, of classFile: ClassFile) -> PassedName? {
    guard let call = operands(ofCallAt: offset, in: method, of: classFile), call.operands.indices.contains(slot)
    else { return nil }
    return PassedName(call.operands[slot])
}

/// The classes that a method names, by a class constant or by a text that can
/// be the name of one. A class can pass through other methods or variables
/// before the method looks for a member of it.
func classesNamed(in code: CodeAttribute, of classFile: ClassFile) -> [String] {
    var names: [String] = []
    for insn in code.instructions where [.ldc, .ldcW].contains(insn.opcode) {
        guard case .constantPool(let index) = insn.operand, case .one(let value)? = ldcValue(classFile, index: index) else {
            continue
        }
        switch value {
        case .type(let type) where !type.hasPrefix("["): names.append(type)
        case .constant(let text)
        where text.contains(".") && text.allSatisfy({ $0.isLetter || $0.isNumber || "._$".contains($0) }):
            names.append(text.replacingOccurrences(of: ".", with: "/"))
        default: break
        }
    }
    return names
}

/// The constant that code compares the name of a method with, after the call
/// of `Method.getName` at `offset`. Such code looks through all methods of a
/// class for one to call.
func comparedMethodName(after offset: Int, in code: CodeAttribute, of classFile: ClassFile) -> String? {
    let all = code.instructions
    guard let call = all.firstIndex(where: { $0.offset == offset }) else { return nil }
    func text(at index: Int) -> String? {
        guard all.indices.contains(index), [.ldc, .ldcW].contains(all[index].opcode),
            case .constantPool(let entry) = all[index].operand,
            case .one(.constant(let text))? = ldcValue(classFile, index: entry)
        else { return nil }
        return text
    }
    func compares(at index: Int) -> Bool {
        guard all.indices.contains(index), all[index].opcode == .invokevirtual,
            case .constantPool(let entry) = all[index].operand,
            let target = methodTarget(classFile: classFile, index: entry, source: classFile.thisClass)
        else { return false }
        return target.owner == "java/lang/String" && target.name == "equals"
    }
    if let name = text(at: call + 1), compares(at: call + 2) { return name }
    guard compares(at: call + 1) else { return nil }
    // Before the call is only what loads the method.
    return (max(0, call - 4) ..< call).reversed().lazy.compactMap(text).first
}
