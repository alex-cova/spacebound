import Cache
import ClassFile
import Foundation

/// A semantic action that one method's scan performed on the reachability
/// session. Replaying the actions on a fresh session reproduces the scan's
/// effect without decoding the method's bytecode again. Actions only carry
/// the semantic inputs (classes, members, virtual sites, hints); the session
/// still resolves them against the current hierarchy, so unchanged methods can
/// reuse their summaries across edits of other method bodies.
enum ScanAction: Sendable, Equatable {
    case noteClass(String)
    case noteInitialized(String, Bool)
    case noteObjects(String, Bool)
    case noteCall(MethodRef)
    case enqueue(MethodRef)
    case ensureLoaded(String)
    case ensureLoadedWithSuperclasses(String)
    case noteHookEdges(caller: String?, owner: String, name: String, descriptor: String)
    case recordSite(VirtualSite)
    case follow(ReachabilityHint)
    case noteMemberTypes(String)
    case noteSearchedMethod(String)
    case noteEnumLookup(MethodRef)
    case noteEnumToken(String)
    case noteConstantOwner(owner: String, name: String, descriptor: String)
    case deadSkipped(MethodRef)
    case keepCharsets
    case keepBaseCharsets
    case notePrintStreams
    case noteStandardStreams
    case serviceHint(ReachabilityHint)
    case insertNamedClass(String)
    case insertNamedPlatformInterface(String)
    case insertSetterClass(String)
    case recordReflectedExternalMethod(String, String)
    case recordExternalClass(String)
    case recordDynamicSite(DynamicSite)
    case namedByText(String)
    case poolScan(MethodRef)
    case methodHandle(caller: MethodRef, kind: UInt8, refIndex: Int)
    case springDataRepositoryCall(owner: String, name: String)
    case springBeanDefinitionFactory(owner: String, name: String, descriptor: String, offset: Int, caller: String)
    case reflectionGetMethod(owner: String, name: String, descriptor: String, offset: Int, caller: String)
    case keepConstructors(String)
    case reflectionInference(MethodRef)
    case textCall(owner: String, name: String, descriptor: String, offset: Int)
    case passedName(slot: Int)
}

/// Stable key for everything that changes which actions one method scan
/// records. The dead-invoke set only matters for the Formatter arm class,
/// appended per method by `summaryVariant`.
public func reachabilitySummaryConfigKey(
    keepsNamedConstructors: Bool, externalOwnerSites: Bool, inferReflection: Bool,
    namedTextClasses: Set<String>?, inferenceClasses: Set<String>?
) -> String {
    var parts = [
        "reachability-summary-v5",
        "keepsNamed=\(keepsNamedConstructors)",
        "externalOwnerSites=\(externalOwnerSites)",
        "inferReflection=\(inferReflection)",
    ]
    // Which classes are in them is a fact of the scans that ask.
    parts.append("namedText=\(namedTextClasses != nil)")
    parts.append("inference=\(inferenceClasses != nil)")
    return cacheKey(parts: parts)
}

func reachabilityDeadVariant(_ deadInvokes: Set<DeadInvoke>) -> String {
    let deadParts = deadInvokes.map {
        "\($0.caller.className)|\($0.caller.name)|\($0.caller.descriptor)|\($0.owner)|\($0.name)|\($0.descriptor)|\($0.conversion)"
    }.sorted()
    var parts = ["dead=\(deadParts.count)"]
    parts += deadParts
    return cacheKey(parts: parts)
}

func reachabilityDeadVariants(_ deadInvokes: Set<DeadInvoke>) -> [MethodRef: String] {
    Dictionary(grouping: deadInvokes, by: \.caller).mapValues { reachabilityDeadVariant(Set($0)) }
}

// MARK: - Binary coding

final class SummaryStringTable {
    var entries: [String] = []
    private var indices: [String: UInt32] = [:]

    func intern(_ value: String) -> UInt32 {
        if let existing = indices[value] { return existing }
        let index = UInt32(entries.count)
        entries.append(value)
        indices[value] = index
        return index
    }
}

struct SummaryWriter {
    var bytes: [UInt8] = []
    var stringTable: SummaryStringTable?

    mutating func u8(_ value: UInt8) { bytes.append(value) }
    mutating func bool(_ value: Bool) { bytes.append(value ? 1 : 0) }
    mutating func u32(_ value: UInt32) {
        bytes.append(UInt8(truncatingIfNeeded: value))
        bytes.append(UInt8(truncatingIfNeeded: value >> 8))
        bytes.append(UInt8(truncatingIfNeeded: value >> 16))
        bytes.append(UInt8(truncatingIfNeeded: value >> 24))
    }
    mutating func int(_ value: Int) { u32(UInt32(bitPattern: Int32(truncatingIfNeeded: value))) }
    mutating func string(_ value: String) {
        if let stringTable {
            u32(stringTable.intern(value))
            return
        }
        rawString(value)
    }
    mutating func rawString(_ value: String) {
        let utf8 = Array(value.utf8)
        u32(UInt32(utf8.count))
        bytes.append(contentsOf: utf8)
    }
    mutating func optionalString(_ value: String?) {
        if let value {
            bool(true)
            string(value)
        } else {
            bool(false)
        }
    }
    mutating func strings(_ values: [String]) {
        u32(UInt32(values.count))
        for value in values { string(value) }
    }
    mutating func methodRef(_ value: MethodRef) {
        string(value.className)
        string(value.name)
        string(value.descriptor)
    }
    mutating func hint(_ value: ReachabilityHint) {
        string(value.type)
        optionalString(value.source)
        optionalString(value.condition)
        bool(value.presentOnly)
        bool(value.allConstructors)
        bool(value.publicConstructors)
        bool(value.allMethods)
        bool(value.publicMethods)
        u32(UInt32(value.methods.count))
        for method in value.methods {
            string(method.name)
            optionalString(method.parameters)
        }
        bool(value.methodsArePublic)
        strings(value.fields)
        bool(value.allFields)
        bool(value.publicFields)
        bool(value.queryMethods)
        bool(value.queryPublicMethods)
        bool(value.queryConstructors)
        bool(value.queryPublicConstructors)
        bool(value.requestsResources)
        strings(value.resourcePatterns)
        strings(value.proxyInterfaces)
    }
    mutating func virtualSite(_ value: VirtualSite) {
        string(value.receiverRoot)
        string(value.name)
        string(value.descriptor)
        bool(value.isInterface)
        optionalString(value.package.map(String.init))
    }
    mutating func dynamicSite(_ value: DynamicSite) {
        string(value.className)
        string(value.methodName)
        string(value.descriptor)
        int(value.offset)
    }
}

struct SummaryReader {
    let bytes: [UInt8]
    var position: Int
    let end: Int
    var stringTable: [String]?

    init(bytes: [UInt8], start: Int, end: Int, stringTable: [String]? = nil) {
        self.bytes = bytes
        self.position = start
        self.end = end
        self.stringTable = stringTable
    }

    var remaining: Int { end - position }

    mutating func u8() -> UInt8? {
        guard position < end else { return nil }
        defer { position += 1 }
        return bytes[position]
    }
    mutating func bool() -> Bool? {
        guard let value = u8() else { return nil }
        guard value <= 1 else { return nil }
        return value == 1
    }
    mutating func u32() -> UInt32? {
        guard remaining >= 4 else { return nil }
        let value = UInt32(bytes[position])
            | UInt32(bytes[position + 1]) << 8
            | UInt32(bytes[position + 2]) << 16
            | UInt32(bytes[position + 3]) << 24
        position += 4
        return value
    }
    mutating func int() -> Int? {
        guard let value = u32() else { return nil }
        return Int(Int32(bitPattern: value))
    }
    mutating func string() -> String? {
        if let stringTable {
            guard let index = u32(), let index = Int(exactly: index), index < stringTable.count else { return nil }
            return stringTable[index]
        }
        return rawString()
    }
    mutating func rawString() -> String? {
        guard let count = u32(), let count = Int(exactly: count), remaining >= count else { return nil }
        let value = String(decoding: bytes[position ..< position + count], as: UTF8.self)
        position += count
        return value
    }
    mutating func optionalString() -> String?? {
        guard let present = bool() else { return nil }
        guard present else { return .some(nil) }
        guard let value = string() else { return nil }
        return .some(value)
    }
    mutating func strings() -> [String]? {
        guard let count = u32(), let count = Int(exactly: count), count <= remaining / 4 + 1 else { return nil }
        var values: [String] = []
        values.reserveCapacity(count)
        for _ in 0 ..< count {
            guard let value = string() else { return nil }
            values.append(value)
        }
        return values
    }
    mutating func methodRef() -> MethodRef? {
        guard let className = string(), let name = string(), let descriptor = string() else { return nil }
        return MethodRef(className: className, name: name, descriptor: descriptor)
    }
    mutating func hint() -> ReachabilityHint? {
        guard let type = string(), let rawSource = optionalString(), let rawCondition = optionalString(),
            let presentOnly = bool(), let allConstructors = bool(), let publicConstructors = bool(),
            let allMethods = bool(), let publicMethods = bool(), let methodCount = u32(),
            let methodCount = Int(exactly: methodCount), methodCount <= remaining / 2 + 1,
            let methodsArePublic = bool()
        else { return nil }
        var methods: [ReachabilityHint.Method] = []
        methods.reserveCapacity(methodCount)
        for _ in 0 ..< methodCount {
            guard let name = string(), let parameters = optionalString() else { return nil }
            methods.append(.init(name: name, parameters: parameters))
        }
        guard let fields = strings(), let allFields = bool(), let publicFields = bool(),
            let queryMethods = bool(), let queryPublicMethods = bool(), let queryConstructors = bool(),
            let queryPublicConstructors = bool(), let requestsResources = bool(),
            let resourcePatterns = strings(), let proxyInterfaces = strings()
        else { return nil }
        var hint = ReachabilityHint(type: type, condition: rawCondition)
        hint.source = rawSource
        hint.presentOnly = presentOnly
        hint.allConstructors = allConstructors
        hint.publicConstructors = publicConstructors
        hint.allMethods = allMethods
        hint.publicMethods = publicMethods
        hint.methods = methods
        hint.methodsArePublic = methodsArePublic
        hint.fields = fields
        hint.allFields = allFields
        hint.publicFields = publicFields
        hint.queryMethods = queryMethods
        hint.queryPublicMethods = queryPublicMethods
        hint.queryConstructors = queryConstructors
        hint.queryPublicConstructors = queryPublicConstructors
        hint.requestsResources = requestsResources
        hint.resourcePatterns = resourcePatterns
        hint.proxyInterfaces = proxyInterfaces
        return hint
    }
    mutating func virtualSite() -> VirtualSite? {
        guard let receiverRoot = string(), let name = string(), let descriptor = string(),
            let isInterface = bool(), let rawPackage = optionalString()
        else { return nil }
        return VirtualSite(
            receiverRoot: receiverRoot, name: name, descriptor: descriptor,
            isInterface: isInterface, package: rawPackage.map { Substring($0) })
    }
    mutating func dynamicSite() -> DynamicSite? {
        guard let className = string(), let methodName = string(), let descriptor = string(),
            let offset = int()
        else { return nil }
        return DynamicSite(className: className, methodName: methodName, descriptor: descriptor, offset: offset)
    }
}

func encodeAction(_ action: ScanAction) -> [UInt8] {
    var writer = SummaryWriter()
    writeAction(action, to: &writer)
    return writer.bytes
}

private func writeAction(_ action: ScanAction, to writer: inout SummaryWriter) {
    switch action {
    case .noteClass(let name):
        writer.u8(0); writer.string(name)
    case .noteInitialized(let name, let makesObjects):
        writer.u8(1); writer.string(name); writer.bool(makesObjects)
    case .noteObjects(let name, let evenIfAbstract):
        writer.u8(2); writer.string(name); writer.bool(evenIfAbstract)
    case .noteCall(let ref):
        writer.u8(3); writer.methodRef(ref)
    case .enqueue(let ref):
        writer.u8(4); writer.methodRef(ref)
    case .ensureLoaded(let name):
        writer.u8(5); writer.string(name)
    case .ensureLoadedWithSuperclasses(let name):
        writer.u8(6); writer.string(name)
    case .noteHookEdges(let caller, let owner, let name, let descriptor):
        writer.u8(7); writer.optionalString(caller); writer.string(owner); writer.string(name); writer.string(descriptor)
    case .recordSite(let site):
        writer.u8(8); writer.virtualSite(site)
    case .follow(let hint):
        writer.u8(9); writer.hint(hint)
    case .noteMemberTypes(let name):
        writer.u8(10); writer.string(name)
    case .noteSearchedMethod(let name):
        writer.u8(11); writer.string(name)
    case .noteEnumLookup(let ref):
        writer.u8(12); writer.methodRef(ref)
    case .noteEnumToken(let name):
        writer.u8(13); writer.string(name)
    case .noteConstantOwner(let owner, let name, let descriptor):
        writer.u8(14); writer.string(owner); writer.string(name); writer.string(descriptor)
    case .deadSkipped(let ref):
        writer.u8(15); writer.methodRef(ref)
    case .keepCharsets:
        writer.u8(16)
    case .notePrintStreams:
        writer.u8(17)
    case .noteStandardStreams:
        writer.u8(18)
    case .serviceHint(let hint):
        writer.u8(19); writer.hint(hint)
    case .insertNamedClass(let name):
        writer.u8(20); writer.string(name)
    case .insertNamedPlatformInterface(let name):
        writer.u8(21); writer.string(name)
    case .insertSetterClass(let name):
        writer.u8(22); writer.string(name)
    case .recordReflectedExternalMethod(let owner, let name):
        writer.u8(23); writer.string(owner); writer.string(name)
    case .recordExternalClass(let name):
        writer.u8(24); writer.string(name)
    case .recordDynamicSite(let site):
        writer.u8(25); writer.dynamicSite(site)
    case .namedByText(let name):
        writer.u8(26); writer.string(name)
    case .poolScan(let ref):
        writer.u8(27); writer.methodRef(ref)
    case .methodHandle(let caller, let kind, let refIndex):
        writer.u8(28); writer.methodRef(caller); writer.u8(kind); writer.int(refIndex)
    case .springDataRepositoryCall(let owner, let name):
        writer.u8(29); writer.string(owner); writer.string(name)
    case .springBeanDefinitionFactory(let owner, let name, let descriptor, let offset, let caller):
        writer.u8(30); writer.string(owner); writer.string(name); writer.string(descriptor)
        writer.int(offset); writer.string(caller)
    case .reflectionGetMethod(let owner, let name, let descriptor, let offset, let caller):
        writer.u8(31); writer.string(owner); writer.string(name); writer.string(descriptor)
        writer.int(offset); writer.string(caller)
    case .keepConstructors(let name):
        writer.u8(32); writer.string(name)
    case .reflectionInference(let ref):
        writer.u8(33); writer.methodRef(ref)
    case .textCall(let owner, let name, let descriptor, let offset):
        writer.u8(34); writer.string(owner); writer.string(name); writer.string(descriptor); writer.int(offset)
    case .passedName(let slot):
        writer.u8(35); writer.int(slot)
    case .keepBaseCharsets:
        writer.u8(36)
    }
}

private func decodeAction(_ reader: inout SummaryReader) -> ScanAction? {
    guard let tag = reader.u8() else { return nil }
    switch tag {
    case 0:
        guard let name = reader.string() else { return nil }
        return .noteClass(name)
    case 1:
        guard let name = reader.string(), let makesObjects = reader.bool() else { return nil }
        return .noteInitialized(name, makesObjects)
    case 2:
        guard let name = reader.string(), let evenIfAbstract = reader.bool() else { return nil }
        return .noteObjects(name, evenIfAbstract)
    case 3:
        guard let ref = reader.methodRef() else { return nil }
        return .noteCall(ref)
    case 4:
        guard let ref = reader.methodRef() else { return nil }
        return .enqueue(ref)
    case 5:
        guard let name = reader.string() else { return nil }
        return .ensureLoaded(name)
    case 6:
        guard let name = reader.string() else { return nil }
        return .ensureLoadedWithSuperclasses(name)
    case 7:
        guard let rawCaller = reader.optionalString(), let owner = reader.string(),
            let name = reader.string(), let descriptor = reader.string()
        else { return nil }
        return .noteHookEdges(caller: rawCaller, owner: owner, name: name, descriptor: descriptor)
    case 8:
        guard let site = reader.virtualSite() else { return nil }
        return .recordSite(site)
    case 9:
        guard let hint = reader.hint() else { return nil }
        return .follow(hint)
    case 10:
        guard let name = reader.string() else { return nil }
        return .noteMemberTypes(name)
    case 11:
        guard let name = reader.string() else { return nil }
        return .noteSearchedMethod(name)
    case 12:
        guard let ref = reader.methodRef() else { return nil }
        return .noteEnumLookup(ref)
    case 13:
        guard let name = reader.string() else { return nil }
        return .noteEnumToken(name)
    case 14:
        guard let owner = reader.string(), let name = reader.string(), let descriptor = reader.string() else { return nil }
        return .noteConstantOwner(owner: owner, name: name, descriptor: descriptor)
    case 15:
        guard let ref = reader.methodRef() else { return nil }
        return .deadSkipped(ref)
    case 16:
        return .keepCharsets
    case 36:
        return .keepBaseCharsets
    case 17:
        return .notePrintStreams
    case 18:
        return .noteStandardStreams
    case 19:
        guard let hint = reader.hint() else { return nil }
        return .serviceHint(hint)
    case 20:
        guard let name = reader.string() else { return nil }
        return .insertNamedClass(name)
    case 21:
        guard let name = reader.string() else { return nil }
        return .insertNamedPlatformInterface(name)
    case 22:
        guard let name = reader.string() else { return nil }
        return .insertSetterClass(name)
    case 23:
        guard let owner = reader.string(), let name = reader.string() else { return nil }
        return .recordReflectedExternalMethod(owner, name)
    case 24:
        guard let name = reader.string() else { return nil }
        return .recordExternalClass(name)
    case 25:
        guard let site = reader.dynamicSite() else { return nil }
        return .recordDynamicSite(site)
    case 26:
        guard let name = reader.string() else { return nil }
        return .namedByText(name)
    case 27:
        guard let ref = reader.methodRef() else { return nil }
        return .poolScan(ref)
    case 28:
        guard let caller = reader.methodRef(), let kind = reader.u8(), let refIndex = reader.int() else { return nil }
        return .methodHandle(caller: caller, kind: kind, refIndex: refIndex)
    case 29:
        guard let owner = reader.string(), let name = reader.string() else { return nil }
        return .springDataRepositoryCall(owner: owner, name: name)
    case 30:
        guard let owner = reader.string(), let name = reader.string(), let descriptor = reader.string(),
            let offset = reader.int(), let caller = reader.string()
        else { return nil }
        return .springBeanDefinitionFactory(
            owner: owner, name: name, descriptor: descriptor, offset: offset, caller: caller)
    case 31:
        guard let owner = reader.string(), let name = reader.string(), let descriptor = reader.string(),
            let offset = reader.int(), let caller = reader.string()
        else { return nil }
        return .reflectionGetMethod(
            owner: owner, name: name, descriptor: descriptor, offset: offset, caller: caller)
    case 32:
        guard let name = reader.string() else { return nil }
        return .keepConstructors(name)
    case 33:
        guard let ref = reader.methodRef() else { return nil }
        return .reflectionInference(ref)
    case 34:
        guard let owner = reader.string(), let name = reader.string(), let descriptor = reader.string(),
            let offset = reader.int()
        else { return nil }
        return .textCall(owner: owner, name: name, descriptor: descriptor, offset: offset)
    case 35:
        guard let slot = reader.int() else { return nil }
        return .passedName(slot: slot)
    default:
        return nil
    }
}

/// The facts of a summary, after its string table.
private func decodeFacts(_ reader: inout SummaryReader) -> [(fact: String, answer: String)]? {
    guard let count = reader.u32(), let count = Int(exactly: count), count <= reader.remaining / 2 else { return nil }
    var facts: [(fact: String, answer: String)] = []
    facts.reserveCapacity(count)
    for _ in 0 ..< count {
        guard let fact = reader.string(), let answer = reader.string() else { return nil }
        facts.append((fact, answer))
    }
    return facts
}

/// One method's summary, decoded.
struct DecodedSummary: Sendable {
    let facts: [(fact: String, answer: String)]
    let actions: [ScanAction]
}

private func decodeEntry(_ bytes: [UInt8], range: Range<Int>) -> DecodedSummary? {
    var header = SummaryReader(bytes: bytes, start: range.lowerBound, end: range.upperBound)
    guard let count = header.u32(), let count = Int(exactly: count), count <= header.remaining / 4
    else { return nil }
    var table: [String] = []
    table.reserveCapacity(count)
    for _ in 0 ..< count {
        guard let value = header.rawString() else { return nil }
        table.append(value)
    }
    var reader = SummaryReader(bytes: bytes, start: header.position, end: range.upperBound, stringTable: table)
    guard let facts = decodeFacts(&reader) else { return nil }
    var actions: [ScanAction] = []
    while reader.position < reader.end {
        guard let action = decodeAction(&reader) else { return nil }
        actions.append(action)
    }
    return DecodedSummary(facts: facts, actions: actions)
}

/// `work` for each of `count` indices on at most `workers` threads. Each
/// worker takes a run of indices and has its own results.
private func inParallel<T>(_ count: Int, workers: Int, _ work: (Int) -> T?) -> [(Int, T)] {
    let workers = max(1, min(workers, count))
    if workers == 1 { return (0 ..< count).compactMap { index in work(index).map { (index, $0) } } }
    let results = Results<T>(workers: workers)
    withoutActuallyEscaping(work) { work in
        let work = Unchecked(work)
        DispatchQueue.concurrentPerform(iterations: workers) { worker in
            var found: [(Int, T)] = []
            for index in (count * worker / workers) ..< (count * (worker + 1) / workers) {
                if let value = work.value(index) { found.append((index, value)) }
            }
            results.set(worker, found)
        }
    }
    return results.values.flatMap { $0 }
}

private struct Unchecked<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

private final class Results<T>: @unchecked Sendable {
    var values: [[(Int, T)]]
    private let lock = NSLock()
    init(workers: Int) { values = Array(repeating: [], count: workers) }
    func set(_ worker: Int, _ found: [(Int, T)]) { lock.withLock { values[worker] = found } }
}

// MARK: - Persistent store

/// Persistent per-method scan summaries for incremental reachability. The
/// file is content-keyed: each entry is valid only for one method, one byte
/// digest of its class and one session variant. Missing/corrupt files are a
/// safe miss and are replaced on the next save.
public final class ReachabilitySummaryStore: @unchecked Sendable {
    struct EntryKey: Hashable {
        let className: String
        let methodName: String
        let descriptor: String
        let classDigest: String
        let variant: String
    }

    private let fileURL: URL?
    private let deltaURL: URL?
    private var archive: [UInt8] = []
    private var payloadRanges: [Range<Int>] = []
    private var priorPayloads: [EntryKey: Int] = [:]
    private var priorOrder: [EntryKey] = []
    private var deltaEntries: [(EntryKey, [UInt8])] = []
    private var deltaIndex: [EntryKey: Int] = [:]
    private var newEntries: [EntryKey: [UInt8]] = [:]
    /// A payload of the file, decoded ahead or not. It is kept until it has
    /// been replayed: a search scans a method once, and keeping what it read
    /// for all of them costs memory. One asked for again is decoded again.
    private enum Payload {
        case encoded, used
        case ahead(DecodedSummary)
    }
    private var decoded: [Payload] = []
    /// How many of each block of payloads were decoded for a lookup.
    private var asked: [Int: Int] = [:]
    /// Payloads that are near in the file are mostly of one program.
    private static let block = 4096
    /// The threads that decode, as `-j` has it.
    public var jobs = 1
    private var dirty = false
    public private(set) var hits = 0
    public private(set) var misses = 0
    public private(set) var recorded = 0
    public private(set) var priorCount = 0
    public private(set) var unreadable = false
    public private(set) var deltaWrites = 0
    public private(set) var fullWrites = 0
    public private(set) var deltaRewrites = 0
    public private(set) var fullCompactions = 0
    /// The bytes of the files that `save` wrote as a whole.
    public private(set) var fullBytesWritten = 0
    public private(set) var verificationChecks = 0
    public private(set) var verificationFailure: String?
    public let formatCache: FormatCollectionCache
    private let formatURL: URL?
    public private(set) var loadSeconds = 0.0
    public private(set) var saveSeconds = 0.0
    public private(set) var decodeSeconds = 0.0
    public var replaySeconds = 0.0
    public var scanSeconds = 0.0
    public var scanCount = 0
    public var drainSeconds = 0.0
    public var formatSeconds = 0.0
    public var startSeconds = 0.0

    public init(fileURL: URL?) {
        self.fileURL = fileURL
        self.deltaURL = fileURL?.appendingPathExtension("delta")
        let formatURL = fileURL?.deletingPathExtension().appendingPathExtension("fmt")
        self.formatURL = formatURL
        self.formatCache = FormatCollectionCache(fileURL: formatURL)
        let started = Date()
        load()
        loadSeconds = Date().timeIntervalSince(started)
    }

    public var hasFile: Bool { fileURL != nil }

    public func noteVerification() { verificationChecks += 1 }
    public func noteVerificationFailure(_ message: String) {
        if verificationFailure == nil { verificationFailure = message }
    }

    private static let magic: [UInt8] = Array("SBRH".utf8)
    private static let version: UInt32 = 6

    private func load() {
        guard let fileURL, FileManager.default.fileExists(atPath: fileURL.path) else { return }
        loadedIdentity = Self.identity(fileURL) + Self.identity(deltaURL)
        guard let bytes = Sealed.bytes(of: fileURL), bytes.count >= 12, Array(bytes[0 ..< 4]) == Self.magic else {
            unreadable = true
            return
        }
        var reader = SummaryReader(bytes: bytes, start: 4, end: bytes.count)
        guard let version = reader.u32(), version == Self.version,
            let stringCount = reader.u32(), let stringCount = Int(exactly: stringCount)
        else {
            unreadable = true
            return
        }
        guard stringCount <= reader.remaining / 4 else {
            unreadable = true
            return
        }
        var strings: [String] = []
        strings.reserveCapacity(stringCount)
        for _ in 0 ..< stringCount {
            guard let value = reader.rawString() else {
                unreadable = true
                return
            }
            strings.append(value)
        }
        guard let payloadCount = reader.u32(), let payloadCount = Int(exactly: payloadCount) else {
            unreadable = true
            return
        }
        guard payloadCount <= reader.remaining / 4 else {
            unreadable = true
            return
        }
        var ranges: [Range<Int>] = []
        ranges.reserveCapacity(payloadCount)
        for _ in 0 ..< payloadCount {
            guard let length = reader.u32(), let length = Int(exactly: length),
                length <= reader.remaining
            else {
                unreadable = true
                return
            }
            let start = reader.position
            reader.position += length
            ranges.append(start ..< start + length)
        }
        guard let count = reader.u32(), let count = Int(exactly: count),
            count <= reader.remaining / 24
        else {
            unreadable = true
            return
        }
        var payloads: [EntryKey: Int] = [:]
        payloads.reserveCapacity(count)
        var order: [EntryKey] = []
        order.reserveCapacity(count)
        for _ in 0 ..< count {
            guard let classIndex = reader.u32(), let methodIndex = reader.u32(),
                let descriptorIndex = reader.u32(), let digestIndex = reader.u32(),
                let variantIndex = reader.u32(), let payload = reader.u32(),
                Int(classIndex) < strings.count, Int(methodIndex) < strings.count,
                Int(descriptorIndex) < strings.count, Int(digestIndex) < strings.count,
                Int(variantIndex) < strings.count,
                let payload = Int(exactly: payload), payload < ranges.count
            else {
                unreadable = true
                return
            }
            let key = EntryKey(
                className: strings[Int(classIndex)], methodName: strings[Int(methodIndex)],
                descriptor: strings[Int(descriptorIndex)], classDigest: strings[Int(digestIndex)],
                variant: strings[Int(variantIndex)])
            payloads[key] = payload
            order.append(key)
        }
        // `ObjectCache.prune` removes what was not used for the longest time.
        utimes(fileURL.path, nil)
        archive = bytes
        payloadRanges = ranges
        priorPayloads = payloads
        priorOrder = order
        priorCount = payloads.count
        loadDelta()
        decoded = Array(repeating: .encoded, count: payloadRanges.count)
        asked = [:]
    }

    private static let deltaMagic: [UInt8] = Array("SBRD".utf8)
    private static let deltaVersion: UInt32 = 2
    /// Of one file of summaries. The oldest entries go first.
    static let byteLimit = 256 << 20

    /// What the file is now, to tell whether another build replaced it.
    private static func identity(_ url: URL?) -> String {
        guard let url, let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        else { return "" }
        return "\(attributes[.systemFileNumber] ?? 0) \(attributes[.size] ?? 0)"
    }

    private var loadedIdentity = ""

    private func loadDelta() {
        guard let deltaURL, FileManager.default.fileExists(atPath: deltaURL.path),
            let bytes = Sealed.bytes(of: deltaURL)
        else { return }
        guard bytes.count >= 12, Array(bytes[0 ..< 4]) == Self.deltaMagic else { return }
        var reader = SummaryReader(bytes: bytes, start: 4, end: bytes.count)
        guard let version = reader.u32(), version == Self.deltaVersion,
            let count = reader.u32(), let count = Int(exactly: count), count <= 1_000_000
        else { return }
        var entries: [(EntryKey, [UInt8])] = []
        entries.reserveCapacity(count)
        for _ in 0 ..< count {
            guard let className = reader.rawString(), let methodName = reader.rawString(),
                let descriptor = reader.rawString(), let digest = reader.rawString(),
                let variant = reader.rawString(), let length = reader.u32(),
                let length = Int(exactly: length), length <= reader.remaining
            else { return }
            let payload = Array(bytes[reader.position ..< reader.position + length])
            reader.position += length
            entries.append((EntryKey(
                className: className, methodName: methodName, descriptor: descriptor,
                classDigest: digest, variant: variant), payload))
        }
        guard reader.position == bytes.count else { return }
        for (key, payload) in entries {
            let start = archive.count
            archive.append(contentsOf: payload)
            let index = priorPayloads[key]
            payloadRanges.append(start ..< archive.count)
            if index == nil {
                priorOrder.append(key)
            }
            priorPayloads[key] = payloadRanges.count - 1
            if let existing = deltaIndex[key] {
                deltaEntries[existing] = (key, payload)
            } else {
                deltaIndex[key] = deltaEntries.count
                deltaEntries.append((key, payload))
            }
        }
        priorCount = priorPayloads.count
    }

    /// Take what the files have now, keeping what this build recorded.
    private func reload() {
        archive = []
        payloadRanges = []
        priorPayloads = [:]
        priorOrder = []
        decoded = []
        asked = [:]
        deltaEntries = []
        deltaIndex = [:]
        priorCount = 0
        unreadable = false
        load()
    }

    private func encodeDelta(_ entries: [(EntryKey, [UInt8])]) -> [UInt8] {
        var writer = SummaryWriter()
        writer.bytes = Self.deltaMagic
        writer.u32(Self.deltaVersion)
        writer.u32(UInt32(entries.count))
        for (key, payload) in entries {
            writer.rawString(key.className)
            writer.rawString(key.methodName)
            writer.rawString(key.descriptor)
            writer.rawString(key.classDigest)
            writer.rawString(key.variant)
            writer.u32(UInt32(payload.count))
            writer.bytes.append(contentsOf: payload)
        }
        return writer.bytes
    }

    private func key(_ ref: MethodRef, _ classDigest: String, _ variant: String) -> EntryKey {
        EntryKey(
            className: ref.className, methodName: ref.name, descriptor: ref.descriptor,
            classDigest: classDigest, variant: variant)
    }

    /// What a class is now: the key of its members, which the driver knows
    /// also for one that is not loaded.
    public var classToken: ((String) -> String)?

    /// The actions of one method under this class digest and session variant,
    /// or nil when there is no summary whose facts still have their answers.
    /// The summaries of `methods` that have one of `needed`, in the order of
    /// `methods`. Of each method the first of `variants` that there is counts.
    func entries(
        performing needed: [ScanAction], of methods: [(ref: MethodRef, digest: String, variants: [String])],
        usesThreadPool: Bool
    ) -> [(performed: [ScanAction], facts: [(fact: String, answer: String)])] {
        let payloads: [([UInt8]?, Range<Int>, withoutPool: Bool)?] = methods.map { method in
            for variant in method.variants {
                let key = key(method.ref, method.digest, variant)
                // The last of the variants is the one without the pool.
                let withoutPool = variant == method.variants.last
                if let new = newEntries[key] { return (new, 0 ..< new.count, withoutPool) }
                if let payload = priorPayloads[key], payload < payloadRanges.count {
                    return (nil, payloadRanges[payload], withoutPool)
                }
            }
            return nil
        }
        return archive.withUnsafeBufferPointer { archive in
            inParallel(payloads.count, workers: jobs) { index in
                guard let (new, range, withoutPool) = payloads[index] else { return nil }
                let own = new ?? Array(archive[range])
                guard let entry = decodeEntry(own, range: 0 ..< own.count) else { return nil }
                // A search that uses the pool scans a method that names it again.
                if usesThreadPool, withoutPool, entry.actions.contains(where: {
                    if case .poolScan = $0 { return true } else { return false }
                }) { return nil }
                let performed = needed.filter(entry.actions.contains)
                return performed.isEmpty ? nil : (performed: performed, facts: entry.facts)
            }
        }.map(\.1)
    }

    func lookup(
        _ ref: MethodRef, classDigest: String, variant: String, answer: (String) -> String = { _ in "" }
    ) -> [ScanAction]? {
        let key = key(ref, classDigest, variant)
        let started = Date()
        defer { decodeSeconds += Date().timeIntervalSince(started) }
        let entry: DecodedSummary?
        if let new = newEntries[key] {
            entry = decodeEntry(new, range: 0 ..< new.count)
        } else if let payload = priorPayloads[key], payload < payloadRanges.count {
            entry = decodedPayload(payload)
        } else {
            entry = nil
        }
        // Checked each time: a later pass can have another answer.
        guard let entry, entry.facts.allSatisfy({ answer($0.fact) == $0.answer }) else {
            misses += 1
            return nil
        }
        hits += 1
        return entry.actions
    }

    /// A summary of the file. A search that asks for a good part of a block
    /// will ask for most of it, so the rest of it is decoded then, by all
    /// jobs. One that asks for a few summaries of a large file decodes at most
    /// eight times as many.
    private func decodedPayload(_ payload: Int) -> DecodedSummary? {
        let block = payload / Self.block
        if case .encoded = decoded[payload] {
            asked[block, default: 0] += 1
            if jobs > 1, asked[block] == Self.block / 8 {
                let first = block * Self.block
                let end = min(first + Self.block, payloadRanges.count)
                let missing = (first ..< end).filter { if case .encoded = decoded[$0] { true } else { false } }
                for (index, entry) in decode(missing.map { payloadRanges[$0] }) {
                    decoded[missing[index]] = .ahead(entry)
                }
            }
        }
        defer { decoded[payload] = .used }
        if case .ahead(let entry) = decoded[payload] { return entry }
        return decodeEntry(archive, range: payloadRanges[payload])
    }

    /// The entries at `ranges` of the file, by position in `ranges`. Each is
    /// decoded from a copy of its bytes: threads that read strings out of one
    /// array spend their time on its reference count.
    private func decode(_ ranges: [Range<Int>]) -> [(Int, DecodedSummary)] {
        archive.withUnsafeBufferPointer { bytes in
            inParallel(ranges.count, workers: jobs) { index in
                let own = Array(bytes[ranges[index]])
                return decodeEntry(own, range: 0 ..< own.count)
            }
        }
    }

    /// Save one method's scan in order. Repeated actions are kept because a
    /// later repeat can observe state changed by actions between the two.
    func record(
        _ ref: MethodRef, classDigest: String, variant: String, facts: [(fact: String, answer: String)] = [],
        actions: [ScanAction]
    ) {
        let table = SummaryStringTable()
        var actionWriter = SummaryWriter()
        actionWriter.stringTable = table
        var seen = Set<[UInt8]>()
        for action in actions {
            let start = actionWriter.bytes.count
            writeAction(action, to: &actionWriter)
            let encoded = Array(actionWriter.bytes[start ..< actionWriter.bytes.count])
            if !seen.insert(encoded).inserted {
                actionWriter.bytes.removeSubrange(start ..< actionWriter.bytes.count)
            }
        }
        var factWriter = SummaryWriter()
        factWriter.stringTable = table
        factWriter.u32(UInt32(facts.count))
        for (fact, answer) in facts {
            factWriter.string(fact)
            factWriter.string(answer)
        }
        var encoded = SummaryWriter()
        encoded.u32(UInt32(table.entries.count))
        for value in table.entries { encoded.rawString(value) }
        encoded.bytes.append(contentsOf: factWriter.bytes)
        encoded.bytes.append(contentsOf: actionWriter.bytes)
        let entry = key(ref, classDigest, variant)
        newEntries[entry] = encoded.bytes
        dirty = true
        recorded += 1
    }

    /// Merge the previous file with the summaries recorded in this build.
    /// Small edits append to a sidecar delta file so a body edit does not
    /// rewrite the whole (tens of MiB) summary; large deltas compact atomically
    /// back into the main file.
    public func save() {
        if let formatURL { formatCache.saveIfDirty(to: formatURL) }
        guard let fileURL, dirty else { return }
        let started = Date()
        defer { saveSeconds += Date().timeIntervalSince(started) }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Programs that have classes in common share this file. Under the lock,
        // what another build added since it was read is kept.
        let lock = open(fileURL.path + ".lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
        guard lock >= 0 else { return }
        defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0 else { return }
        defer { _ = flock(lock, LOCK_UN) }
        if Self.identity(fileURL) + Self.identity(deltaURL) != loadedIdentity { reload() }
        var updatedDelta = deltaEntries
        var updatedIndex = deltaIndex
        for (key, payload) in newEntries {
            if let existing = updatedIndex[key] {
                updatedDelta[existing] = (key, payload)
            } else {
                updatedIndex[key] = updatedDelta.count
                updatedDelta.append((key, payload))
            }
        }
        let baseExists = FileManager.default.fileExists(atPath: fileURL.path)
        let deltaBytes = Sealed.seal(encodeDelta(updatedDelta))
        let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let baseSize = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        let deltaLimit = min(1 << 20, max(64 << 10, baseSize / 4))
        if let deltaURL, baseExists, !unreadable, !updatedDelta.isEmpty,
            deltaBytes.count <= deltaLimit, updatedDelta.count <= 4096
        {
            do {
                try deltaBytes.write(to: deltaURL, options: .atomic)
                dirty = false
                deltaEntries = updatedDelta
                deltaIndex = updatedIndex
                deltaWrites += 1
                if deltaEntries.count > newEntries.count { deltaRewrites += 1 }
                return
            } catch {
                // Fall through to a full atomic write if the delta cannot be saved.
            }
        }
        var records: [EntryKey: [UInt8]] = [:]
        records.reserveCapacity(priorPayloads.count + newEntries.count)
        for key in priorOrder {
            guard newEntries[key] == nil, let index = priorPayloads[key],
                index < payloadRanges.count else { continue }
            records[key] = Array(archive[payloadRanges[index]])
        }
        for (key, bytes) in newEntries { records[key] = bytes }
        // Those of this build are kept, then the latest of the others.
        var size = records.values.reduce(0) { $0 + $1.count }
        for key in priorOrder where size > Self.byteLimit && newEntries[key] == nil {
            size -= records.removeValue(forKey: key)?.count ?? 0
        }
        let strings = SummaryStringTable()
        var payloads: [[UInt8]] = []
        var payloadIndex: [[UInt8]: Int] = [:]
        var recordIndices: [(UInt32, UInt32, UInt32, UInt32, UInt32, UInt32)] = []
        recordIndices.reserveCapacity(records.count)
        // In the order that they were added in, which is that of the limit.
        var ordered = priorOrder.filter { records[$0] != nil && newEntries[$0] == nil }
        ordered += newEntries.keys.sorted {
            ($0.className, $0.methodName, $0.descriptor, $0.classDigest, $0.variant)
                < ($1.className, $1.methodName, $1.descriptor, $1.classDigest, $1.variant)
        }
        for key in ordered {
            guard let bytes = records[key] else { continue }
            let p: Int
            if let existing = payloadIndex[bytes] {
                p = existing
            } else {
                p = payloads.count
                payloads.append(bytes)
                payloadIndex[bytes] = p
            }
            recordIndices.append((
                strings.intern(key.className), strings.intern(key.methodName),
                strings.intern(key.descriptor), strings.intern(key.classDigest),
                strings.intern(key.variant), UInt32(p)))
        }
        var writer = SummaryWriter()
        writer.bytes = Self.magic
        writer.u32(Self.version)
        writer.u32(UInt32(strings.entries.count))
        for value in strings.entries { writer.rawString(value) }
        writer.u32(UInt32(payloads.count))
        for bytes in payloads {
            writer.u32(UInt32(bytes.count))
            writer.bytes.append(contentsOf: bytes)
        }
        writer.u32(UInt32(recordIndices.count))
        for (c, m, d, g, v, p) in recordIndices {
            writer.u32(c); writer.u32(m); writer.u32(d); writer.u32(g); writer.u32(v); writer.u32(p)
        }
        do {
            let sealed = Sealed.seal(writer.bytes)
            try sealed.write(to: fileURL, options: .atomic)
            if let deltaURL { try? FileManager.default.removeItem(at: deltaURL) }
            if !deltaEntries.isEmpty {
                fullCompactions += 1
            }
            deltaEntries = []
            deltaIndex = [:]
            deltaWrites = 0 // counts only the current delta file
            fullWrites += 1
            let format = formatURL.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path) }
            fullBytesWritten += sealed.count + ((format?[.size] as? NSNumber)?.intValue ?? 0)
            dirty = false
        } catch {
            // Cache I/O is best-effort; the build already has its result.
        }
    }
}
