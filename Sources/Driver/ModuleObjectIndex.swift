import Analysis
import Cache
import ClassFile
import Codegen
import Foundation
import BuildSupport

/// One module's entry in the module object index.
private struct ModuleRecord: Sendable {
    var sourceDigest: String
    var signature: String
    var objectDigest: String
    /// Of the facts and their answers when the object was made.
    var factsDigest: String
    /// Numbers in `FactAnswers`, in the order of the encoded facts.
    var facts: [Int32]

    static func digest(of facts: [Int32], in answers: FactAnswers) -> String {
        var stream: [UInt8] = []
        stream.reserveCapacity(facts.count * 32)
        for fact in facts { stream.append(contentsOf: answers.answer(fact).digest) }
        var digest = SHA256.Digest()
        digest.update(stream)
        return digest.finalize()
    }
}

/// The answers of this build to encoded facts, each found once.
/// and known by a number: a program has a few hundred thousand facts, and its
/// modules refer to them some millions of times.
private final class FactAnswers: @unchecked Sendable {
    struct Answer {
        /// Short, and without tabs or newlines.
        let value: String
        /// Of the fact and its answer, as the digest of a record has them.
        let digest: [UInt8]
    }

    /// The encoded facts, by number.
    private(set) var facts: [String]
    /// Numbers by fact, made when first asked for.
    private var numbers: [String: Int32]?
    private var answers: [Answer?]
    private let codegen: CodegenContext
    private let classes: [String: ClassFile]
    private var own: [String: String] = [:]
    private var shapes: [String: String] = [:]
    private var visiting = Set<String>()
    private let lock = NSLock()

    init(codegen: CodegenContext, facts: [String]) {
        self.codegen = codegen
        classes = codegen.hierarchy.classes.all
        self.facts = facts
        answers = Array(repeating: nil, count: facts.count)
    }

    func number(of encoded: String) -> Int32 {
        lock.lock()
        defer { lock.unlock() }
        if numbers == nil {
            numbers = Dictionary(
                facts.enumerated().map { ($1, Int32($0)) }, uniquingKeysWith: { first, _ in first })
        }
        if let known = numbers![encoded] { return known }
        let number = Int32(facts.count)
        facts.append(encoded)
        answers.append(nil)
        numbers![encoded] = number
        return number
    }

    func answer(_ number: Int32) -> Answer {
        lock.lock()
        defer { lock.unlock() }
        if let known = answers[Int(number)] { return known }
        let encoded = facts[Int(number)]
        var parts: [String] = []
        if let fact = Fact(encoded: encoded) {
            parts = [codegen.answer(fact)]
            if case .type(let name) = fact { parts.append(shape(name)) }
        }
        var value = parts.joined(separator: " ")
        if value.utf8.count > 32 || value.utf8.contains(where: { $0 == 9 || $0 == 10 }) {
            value = cacheKey(parts: parts)
        }
        let digest = SHA256.hex(Array("\(encoded)\t\(value)\n".utf8))
        let result = Answer(value: value, digest: Array(digest.utf8.prefix(32)))
        answers[Int(number)] = result
        return result
    }

    /// The metadata of a class together with its superclass and interface
    /// chains, or "" if it is not loaded. Method code is left out: an edit
    /// inside a body is the module's own source digest.
    private func shape(_ name: String) -> String {
        if let known = shapes[name] { return known }
        guard let classFile = classes[name] else { return "" }
        let ownDigest = own[name] ?? ModuleObjectIndex.metadataDigest(classFile)
        own[name] = ownDigest
        guard visiting.insert(name).inserted else { return ownDigest }
        defer { visiting.remove(name) }
        var parts = [ownDigest]
        if let superName = classFile.superClass { parts.append(shape(superName)) }
        for interface in classFile.interfaces { parts.append(shape(interface)) }
        let result = cacheKey(parts: parts)
        shapes[name] = result
        return result
    }
}

/// Why a module's object could not be reused from an earlier build.
enum ModuleMissReason: String, Sendable, CaseIterable {
    case noPriorContext = "no prior cache context (first build or build inputs/options changed)"
    case unreadableIndex = "cache index unreadable or corrupt"
    case newModule = "new module"
    case bodyChanged = "method body changed"
    case metadataChanged = "class structure/metadata changed"
    case signatureChanged = "module signature changed"
    case dependencyChanged = "dependency changed"
    case sourceChanged = "source changed"
}

/// The objects of earlier builds, keyed per module by what code generation
/// read from the rest of the program: the `Fact`s that a module recorded and
/// their answers. A method-body edit changes only the module of that class; a
/// change elsewhere regenerates the modules that asked about it. What is not a
/// fact is in the key of the index file.
struct ModuleObjectIndex: Sendable {
    /// Valid prior object digests by module name.
    let objects: [String: String]
    /// Explainable reasons for modules whose object was not reused.
    let missReasons: [String: ModuleMissReason]
    /// For a module that missed for a changed dependency, one such fact.
    let missFacts: [String: String]
    private let file: URL
    private let globalKey: String
    private let moduleSources: [String: String]
    private let moduleSignatures: [String: String]
    private let answers: FactAnswers
    private let prior: [String: [ModuleRecord]]

    init?(
        cacheDir: String?, compiler: ObjectCompiler, codegen: CodegenContext,
        modules: [(name: String, methods: [MethodInfo], unsupported: [MethodInfo])], program: [String],
        reflection: ReflectionMode, missingMode: MissingClassesMode,
        libraryDigests: [String] = [], digests: DigestCache? = nil
    ) {
        // Library classes have only their names and metadata, not their code,
        // but every module generated here is an app module. Library metadata
        // is part of the context so changing an archive invalidates reuse.
        let digests = digests ?? DigestCache(cacheDir: nil, key: [])
        guard let cacheDir, let executable = Bundle.main.executablePath,
            let programDigest = digests.digest(of: executable)
        else { return nil }
        var parts = [
            "module-index-v9", programDigest, String(describing: reflection), String(describing: missingMode),
            String(loopStripLength),
        ]
        func append(_ name: String, _ values: [String]) {
            parts += [name, String(values.count)] + values
        }
        append("compiler", compiler.identity(for: .ir))
        append("libraries", libraryDigests)
        // Programs with other main classes keep indexes of their own.
        append("program", program)
        append("context", codegen.programKeyParts)
        for (name, bytes) in codegen.jdkData.sorted(by: { $0.key < $1.key }) {
            append("jdk-data", [name, SHA256.hex(bytes)])
        }
        let globalKey = cacheKey(parts: parts)
        self.globalKey = globalKey
        let directory = URL(fileURLWithPath: cacheDir, isDirectory: true)
            .appendingPathComponent("module-index", isDirectory: true)
            .appendingPathComponent("v3", isDirectory: true)
        file = directory.appendingPathComponent(globalKey + ".txt")

        let classes = codegen.hierarchy.classes.all
        var moduleSources: [String: String] = [:]
        var moduleSignatures: [String: String] = [:]
        for module in modules {
            guard let classFile = classes[module.name], let source = classFile.sourceDigest else { return nil }
            moduleSources[module.name] = source
            var signatureParts: [String] = [module.name]
            for method in module.methods {
                signatureParts.append("method:\(method.name)\(method.descriptor)")
            }
            for method in module.unsupported {
                signatureParts.append("unsupported:\(method.name)\(method.descriptor)")
            }
            signatureParts += codegen.stackObjects.signature(ofMethods: module.methods, in: module.name)
            moduleSignatures[module.name] = cacheKey(parts: signatureParts)
        }
        self.moduleSources = moduleSources
        self.moduleSignatures = moduleSignatures
        let prior = Self.read(file)
        let answers = FactAnswers(codegen: codegen, facts: prior.facts)
        self.answers = answers
        self.prior = prior.records
        var candidates: [String: String] = [:]
        var reasons: [String: ModuleMissReason] = [:]
        var facts: [String: String] = [:]
        if let old = prior.answers {
            for name in moduleSignatures.keys {
                let records = prior.records[name] ?? []
                var matchedSource = false
                var matchedSignature = false
                var stale: ModuleRecord?
                for record in records {
                    let sameSource = record.sourceDigest == moduleSources[name]
                    let sameSignature = record.signature == moduleSignatures[name]
                    if sameSource { matchedSource = true }
                    if sameSignature { matchedSignature = true }
                    guard sameSource, sameSignature else { continue }
                    // Not the answers of the last build: a record can be
                    // from before an edit that was undone since.
                    guard ModuleRecord.digest(of: record.facts, in: answers) == record.factsDigest
                    else {
                        stale = record
                        continue
                    }
                    candidates[name] = record.objectDigest
                    break
                }
                guard candidates[name] == nil else { continue }
                if records.isEmpty {
                    reasons[name] = .newModule
                } else if let stale {
                    reasons[name] = .dependencyChanged
                    facts[name] = stale.facts.first { old[Int($0)] != answers.answer($0).value }
                        .flatMap { Fact(encoded: answers.facts[Int($0)])?.description }
                } else if matchedSource {
                    reasons[name] = .signatureChanged
                } else if matchedSignature {
                    let ownType = answers.number(of: Fact.type(name).encoded)
                    let before = Int(ownType) < old.count ? old[Int(ownType)] : nil
                    reasons[name] = before != answers.answer(ownType).value ? .metadataChanged : .bodyChanged
                } else {
                    reasons[name] = .sourceChanged
                }
            }
        } else {
            let reason: ModuleMissReason = prior.unreadable ? .unreadableIndex : .noPriorContext
            for name in moduleSignatures.keys {
                reasons[name] = reason
            }
        }
        objects = candidates
        missReasons = reasons
        missFacts = facts
    }

    /// Record the objects of modules that code generation ran for, keeping
    /// the prior records of modules whose objects were reused.
    func store(updates: [String: (digest: String, facts: Set<Fact>)]) {
        var records = prior
        for name in moduleSources.keys {
            guard let update = updates[name] else { continue }
            let facts = update.facts.union([.type(name)]).map(\.encoded).sorted().map(answers.number(of:))
            let record = ModuleRecord(
                sourceDigest: moduleSources[name]!,
                signature: moduleSignatures[name]!,
                objectDigest: update.digest,
                factsDigest: ModuleRecord.digest(of: facts, in: answers),
                facts: facts)
            var list = records[name] ?? []
            // The same source can have an object for each set of answers that
            // an edit elsewhere goes back and forth between.
            list.removeAll {
                $0.sourceDigest == record.sourceDigest && $0.signature == record.signature
                    && $0.factsDigest == record.factsDigest
            }
            list.append(record)
            if list.count > 16 { list.removeFirst(list.count - 16) }
            records[name] = list
        }
        guard !records.isEmpty else { return }
        // The file numbers the facts that are still used, in their order.
        var used = [Bool](repeating: false, count: answers.facts.count)
        for list in records.values {
            for record in list {
                for fact in record.facts { used[Int(fact)] = true }
            }
        }
        let table = used.indices.filter { used[$0] }.sorted { answers.facts[$0] < answers.facts[$1] }
        var numbers = [[UInt8]](repeating: [], count: used.count)
        var text: [UInt8] = []
        func add(_ part: String, _ end: UInt8) {
            text.append(contentsOf: part.utf8)
            text.append(end)
        }
        let tab = UInt8(ascii: "\t"), newline = UInt8(ascii: "\n")
        add("v3", tab)
        add(globalKey, newline)
        for (number, fact) in table.enumerated() {
            numbers[fact] = Array(String(number).utf8)
            add("fact", tab)
            add(answers.facts[fact], tab)
            add(answers.answer(Int32(fact)).value, newline)
        }
        for (name, list) in records.sorted(by: { $0.key < $1.key }) {
            for record in list {
                add("mod", tab)
                add(name, tab)
                add(record.sourceDigest, tab)
                add(record.signature, tab)
                add(record.objectDigest, tab)
                add(record.factsDigest, tab)
                for (index, fact) in record.facts.enumerated() {
                    if index > 0 { text.append(UInt8(ascii: ",")) }
                    text.append(contentsOf: numbers[Int(fact)])
                }
                text.append(newline)
            }
        }
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text).write(to: file, options: .atomic)
    }

    fileprivate static func metadataDigest(_ file: ClassFile) -> String {
        // Build the exact same length-prefixed byte stream as before in one
        // array, then hash it once instead of calling the hasher for every
        // field/attribute fragment.
        var stream: [UInt8] = []
        stream.reserveCapacity(256)
        var scratch = [UInt8](repeating: 0, count: 24)
        func digits(_ value: Int) -> Range<Int> {
            var index = scratch.count
            var number = value
            if number == 0 {
                index -= 1
                scratch[index] = 48
            } else {
                while number > 0 {
                    index -= 1
                    scratch[index] = UInt8(48 + number % 10)
                    number /= 10
                }
            }
            return index ..< scratch.count
        }
        func addLength(_ count: Int) {
            let range = digits(count)
            stream.append(contentsOf: scratch[range])
            stream.append(58)
        }
        func add(_ text: String) {
            addLength(text.utf8.count)
            stream.append(contentsOf: text.utf8)
        }
        func add(_ number: Int) {
            let range = digits(number)
            if range.count >= 10 {
                stream.append(49)
                stream.append(UInt8(48 + range.count - 10))
            } else {
                stream.append(UInt8(48 + range.count))
            }
            stream.append(58)
            stream.append(contentsOf: scratch[range])
        }
        func add(_ data: Data) {
            add(String(data.count))
            data.withUnsafeBytes { raw in
                stream.append(contentsOf: raw)
            }
        }
        func addAttributes(_ attributes: [AttributeInfo], method: MethodInfo? = nil) {
            for attribute in attributes {
                guard let text = canonicalAttribute(attribute, file: file, method: method) else { continue }
                add(text)
            }
        }
        add(file.thisClass)
        add(file.superClass ?? "")
        add(Int(file.accessFlags))
        add(Int(file.minorVersion))
        add(Int(file.majorVersion))
        for interface in file.interfaces { add(interface) }
        for field in file.fields {
            add(field.name)
            add(field.descriptor)
            add(Int(field.accessFlags))
            addAttributes(field.attributes)
        }
        for method in file.methods {
            add(method.name)
            add(method.descriptor)
            add(Int(method.accessFlags))
            add(method.code != nil ? "code" : "no-code")
            addAttributes(method.attributes, method: method)
        }
        addAttributes(file.attributes)
        var digest = SHA256.Digest()
        digest.update(stream)
        return digest.finalize()
    }

    private struct PriorIndex {
        var records: [String: [ModuleRecord]] = [:]
        /// The encoded facts of the file, by number.
        var facts: [String] = []
        /// Their answers in the last build, by number.
        var answers: [String]?
        var unreadable = false
    }

    private static func read(_ file: URL) -> PriorIndex {
        let exists = FileManager.default.fileExists(atPath: file.path)
        guard let text = try? String(contentsOf: file, encoding: .utf8) else {
            return PriorIndex(unreadable: exists)
        }
        var result = PriorIndex()
        var table: [String] = []
        var answers: [String] = []
        var sawVersion = false
        var malformed = false
        func string(_ bytes: Substring.UTF8View) -> String { String(Substring(bytes)) }
        for line in text.utf8.split(separator: UInt8(ascii: "\n")) {
            let fields = Substring(line).utf8.split(separator: UInt8(ascii: "\t"), omittingEmptySubsequences: false)
            guard let kind = fields.first.map(string) else { continue }
            if kind == "v3", fields.count == 2 {
                sawVersion = true
            } else if kind == "fact", fields.count == 3 {
                let fact = string(fields[1])
                table.append(fact)
                answers.append(string(fields[2]))
            } else if kind == "mod", fields.count == 7 {
                var facts: [Int32] = []
                var number = 0
                var digits = 0
                // By hand: these are most of the file.
                for byte in fields[6] {
                    if byte == UInt8(ascii: ",") {
                        if digits == 0 || number >= table.count { malformed = true }
                        facts.append(Int32(truncatingIfNeeded: number))
                        number = 0
                        digits = 0
                    } else if byte >= 48, byte <= 57, digits < 9 {
                        number = number * 10 + Int(byte - 48)
                        digits += 1
                    } else {
                        malformed = true
                    }
                }
                if digits == 0 || number >= table.count { malformed = true }
                facts.append(Int32(truncatingIfNeeded: number))
                if malformed { break }
                result.records[string(fields[1]), default: []].append(
                    ModuleRecord(
                        sourceDigest: string(fields[2]), signature: string(fields[3]),
                        objectDigest: string(fields[4]), factsDigest: string(fields[5]), facts: facts))
            } else {
                malformed = true
            }
        }
        if !sawVersion || malformed || answers.isEmpty || result.records.isEmpty {
            // An empty or truncated file is a safe cache miss, never a hit.
            return PriorIndex(unreadable: true)
        }
        result.facts = table
        result.answers = answers
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return result
    }

    /// Kept for the old damaged-index unit test and old tooling.
    static func load(_ file: URL, count: Int) -> [String]? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let digests = text.split(separator: "\n").map(String.init)
        guard digests.count == count,
            digests.allSatisfy({ digest in
                digest.utf8.count == 64
                    && digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
            })
        else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return digests
    }
}

// MARK: - Canonical class metadata

private func metadataU16(_ bytes: [UInt8], _ offset: Int) -> Int? {
    guard offset >= 0, offset + 1 < bytes.count else { return nil }
    return Int(bytes[offset]) << 8 | Int(bytes[offset + 1])
}

/// Constant pool entries by value, independent of their pool index. A method
/// body edit can insert a constant and shift every later index; semantic
/// metadata must not change because of that.
private func canonicalPoolValue(
    _ pool: ConstantPool, _ index: Int, _ source: String, depth: Int = 0
) -> String {
    guard depth < 12, let entry = try? pool.entry(at: index, source: source) else { return "?" }
    func utf8(_ at: Int) -> String { (try? pool.utf8(at: at, source: source)) ?? "?" }
    func className(_ at: Int) -> String { (try? pool.className(at: at, source: source)) ?? "?" }
    func nameAndType(_ at: Int) -> String {
        guard let pair = try? pool.nameAndType(at: at, source: source) else { return "?" }
        return "\(pair.name):\(pair.descriptor)"
    }
    switch entry {
    case .utf8(let value): return "U:\(value)"
    case .integer(let value): return "I:\(value)"
    case .long(let value): return "J:\(value)"
    case .float(let value): return "F:\(value.bitPattern)"
    case .double(let value): return "D:\(value.bitPattern)"
    case .class(let nameIndex): return "C:\(utf8(nameIndex))"
    case .string(let stringIndex): return "S:\(utf8(stringIndex))"
    case .fieldref(let classIndex, let nt): return "FR:\(className(classIndex)).\(nameAndType(nt))"
    case .methodref(let classIndex, let nt): return "MR:\(className(classIndex)).\(nameAndType(nt))"
    case .interfaceMethodref(let classIndex, let nt):
        return "IR:\(className(classIndex)).\(nameAndType(nt))"
    case .nameAndType(let nameIndex, let descriptorIndex):
        return "NT:\(utf8(nameIndex)):\(utf8(descriptorIndex))"
    case .methodHandle(let kind, let referenceIndex):
        return "MH:\(kind):\(canonicalPoolValue(pool, referenceIndex, source, depth: depth + 1))"
    case .methodType(let descriptorIndex): return "MT:\(utf8(descriptorIndex))"
    case .dynamic(let bootstrap, let nt): return "DYN:\(bootstrap):\(nameAndType(nt))"
    case .invokeDynamic(let bootstrap, let nt): return "INDY:\(bootstrap):\(nameAndType(nt))"
    case .module(let nameIndex): return "MOD:\(utf8(nameIndex))"
    case .package(let nameIndex): return "PKG:\(utf8(nameIndex))"
    }
}

private func canonicalAnnotationValue(_ value: AnnotationValue) -> String {
    switch value {
    case .string(let text): return "s:\(text)"
    case .primitive(let tag, let bits): return "p:\(tag):\(bits)"
    case .className(let name): return "c:\(name)"
    case .enumConst(let type, let name): return "e:\(type).\(name)"
    case .nested(let annotation): return "n:\(canonicalAnnotation(annotation))"
    case .array(let values): return "[\(values.map(canonicalAnnotationValue).joined(separator: ","))]"
    }
}

private func canonicalAnnotation(_ annotation: RuntimeAnnotation) -> String {
    let members = annotation.members.sorted { $0.name < $1.name }.map {
        "\($0.name)=\(canonicalAnnotationValue($0.value))"
    }
    return "\(annotation.type){\(members.joined(separator: ","))}"
}

private func canonicalRawAttribute(_ attribute: AttributeInfo) -> String {
    "\(attribute.name):raw:\(attribute.data.base64EncodedString())"
}

/// One attribute's semantic content, with constant-pool indices resolved and
/// method bodies excluded (their bytes are the module's source digest).
/// Returns nil for `Code`. Unknown attributes are kept verbatim, conservatively.
private func canonicalAttribute(
    _ attribute: AttributeInfo, file: ClassFile, method: MethodInfo?
) -> String? {
    if attribute.name == "Code" { return nil }
    let pool = file.pool
    let source = file.thisClass
    let bytes = [UInt8](attribute.data)
    switch attribute.name {
    case "Signature":
        guard let index = metadataU16(bytes, 0), let text = try? pool.utf8(at: index, source: source)
        else { return canonicalRawAttribute(attribute) }
        return "Signature:\(text)"
    case "RuntimeVisibleAnnotations":
        guard let list = try? runtimeAnnotations(of: [attribute], pool: pool, source: source)
        else { return canonicalRawAttribute(attribute) }
        return "RVA:" + list.map(canonicalAnnotation).joined(separator: ";")
    case "RuntimeVisibleTypeAnnotations":
        guard let list = try? runtimeTypeAnnotations(of: [attribute], pool: pool, source: source)
        else { return canonicalRawAttribute(attribute) }
        return "RVTA:" + list.map { "\($0.location)=\(canonicalAnnotation($0.annotation))" }.joined(separator: ";")
    case "RuntimeVisibleParameterAnnotations":
        guard let method, let lists = try? runtimeParameterAnnotations(
            of: method, in: file, source: source)
        else { return canonicalRawAttribute(attribute) }
        return "RVPA:" + lists.map { list in
            list.map(canonicalAnnotation).joined(separator: ",")
        }.joined(separator: "|")
    case "AnnotationDefault":
        guard let method, let value = try? annotationDefault(
            of: method, pool: pool, source: source)
        else { return canonicalRawAttribute(attribute) }
        return "AD:\(canonicalAnnotationValue(value))"
    case "MethodParameters":
        guard let method, let entries = try? methodParameters(
            of: method, pool: pool, source: source)
        else { return canonicalRawAttribute(attribute) }
        return "MP:" + entries.map { "\($0.name ?? ""):\($0.accessFlags)" }.joined(separator: ",")
    case "Exceptions":
        guard let count = metadataU16(bytes, 0), bytes.count >= 2 + count * 2 else {
            return canonicalRawAttribute(attribute)
        }
        var names: [String] = []
        for i in 0 ..< count {
            guard let index = metadataU16(bytes, 2 + i * 2),
                let name = try? pool.className(at: index, source: source)
            else { return canonicalRawAttribute(attribute) }
            names.append(name)
        }
        return "Exceptions:" + names.joined(separator: ",")
    case "ConstantValue":
        guard let index = metadataU16(bytes, 0) else { return canonicalRawAttribute(attribute) }
        return "ConstantValue:" + canonicalPoolValue(pool, index, source)
    case "Record":
        guard let components = try? file.recordComponents() else {
            return canonicalRawAttribute(attribute)
        }
        var parts: [String] = []
        for component in components {
            parts.append("\(component.name):\(component.descriptor)")
            let attrs = component.attributes.compactMap {
                canonicalAttribute($0, file: file, method: nil)
            }
            parts.append(attrs.joined(separator: "|"))
        }
        return "Record:" + parts.joined(separator: ";")
    case "InnerClasses":
        guard let count = metadataU16(bytes, 0), bytes.count >= 2 + count * 8 else {
            return canonicalRawAttribute(attribute)
        }
        var parts: [String] = []
        for i in 0 ..< count {
            let base = 2 + i * 8
            guard let innerIndex = metadataU16(bytes, base),
                let outerIndex = metadataU16(bytes, base + 2),
                let nameIndex = metadataU16(bytes, base + 4),
                let flags = metadataU16(bytes, base + 6),
                let inner = try? pool.className(at: innerIndex, source: source)
            else { return canonicalRawAttribute(attribute) }
            let outer = outerIndex == 0 ? "" : (try? pool.className(at: outerIndex, source: source)) ?? "?"
            let innerName = nameIndex == 0 ? "" : (try? pool.utf8(at: nameIndex, source: source)) ?? "?"
            parts.append("\(inner)/\(outer)/\(innerName)/\(flags)")
        }
        return "InnerClasses:" + parts.joined(separator: ";")
    case "EnclosingMethod":
        guard let classIndex = metadataU16(bytes, 0),
            let methodIndex = metadataU16(bytes, 2),
            let owner = try? pool.className(at: classIndex, source: source)
        else { return canonicalRawAttribute(attribute) }
        if methodIndex == 0 { return "EnclosingMethod:\(owner)" }
        guard let pair = try? pool.nameAndType(at: methodIndex, source: source) else {
            return canonicalRawAttribute(attribute)
        }
        return "EnclosingMethod:\(owner).\(pair.name):\(pair.descriptor)"
    case "NestHost":
        guard let index = metadataU16(bytes, 0),
            let name = try? pool.className(at: index, source: source)
        else { return canonicalRawAttribute(attribute) }
        return "NestHost:\(name)"
    case "NestMembers", "PermittedSubclasses":
        guard let count = metadataU16(bytes, 0), bytes.count >= 2 + count * 2 else {
            return canonicalRawAttribute(attribute)
        }
        var names: [String] = []
        for i in 0 ..< count {
            guard let index = metadataU16(bytes, 2 + i * 2),
                let name = try? pool.className(at: index, source: source)
            else { return canonicalRawAttribute(attribute) }
            names.append(name)
        }
        return "\(attribute.name):" + names.joined(separator: ",")
    case "SourceFile":
        guard let index = metadataU16(bytes, 0), let name = try? pool.utf8(at: index, source: source)
        else { return canonicalRawAttribute(attribute) }
        return "SourceFile:\(name)"
    case "BootstrapMethods":
        // Lambda and string-concatenation call sites belong to the method
        // bodies that use them. A body edit that adds a concatenation must not
        // change the structural digest of callers; the class's own source
        // digest already changes. Cross-class inlining has its own dependency
        // key for the inlined body.
        return nil
    case "Synthetic", "Deprecated":
        return attribute.name
    default:
        return canonicalRawAttribute(attribute)
    }
}
