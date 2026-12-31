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
    /// Of the metadata of `dependencies` when the object was made.
    var dependencyDigest: String
    var dependencies: [String]

    /// The digest of the metadata of `dependencies`, or nil if one is gone.
    static func digest(of dependencies: [String], in metadata: [String: String]) -> String? {
        var parts: [String] = []
        parts.reserveCapacity(2 * dependencies.count)
        for name in dependencies {
            guard let digest = metadata[name] else { return nil }
            parts += [name, digest]
        }
        return cacheKey(parts: parts)
    }
}

/// Maps the IR symbols of a module back to the classes they name, so a module
/// records what it actually read from the class hierarchy.
private final class ClassSymbolIndex: @unchecked Sendable {
    private struct Node {
        var firstChild: Int32 = -1
        var nextSibling: Int32 = -1
        var byte: UInt8 = 0
        var classIndex: Int32 = -1
    }
    private let names: [String]
    private var nodes: [Node] = [Node()]

    init(classNames: some Sequence<String>) {
        let sorted = classNames.sorted()
        names = sorted
        for (index, name) in sorted.enumerated() {
            // `scan` starts at the byte after the `sb_` marker.
            let prefix = Array(mangleComponent(name).utf8)
            var node = 0
            for byte in prefix {
                var child = nodes[node].firstChild
                var found: Int32 = -1
                while child != -1 {
                    if nodes[Int(child)].byte == byte {
                        found = child
                        break
                    }
                    child = nodes[Int(child)].nextSibling
                }
                if found == -1 {
                    let added = Int32(nodes.count)
                    nodes.append(Node(byte: byte))
                    nodes[Int(added)].nextSibling = nodes[node].firstChild
                    nodes[node].firstChild = added
                    found = added
                }
                node = Int(found)
            }
            nodes[node].classIndex = Int32(index)
        }
    }

    func dependencies(in text: [UInt8]) -> [String] {
        text.withUnsafeBufferPointer { scan($0) }
    }

    private func scan(_ bytes: UnsafeBufferPointer<UInt8>) -> [String] {
        var found = Set<Int>()
        let count = bytes.count
        var i = 0
        while i + 2 < count {
            if bytes[i] == 115 && bytes[i + 1] == 98 && bytes[i + 2] == 95 { // "sb_"
                var node = 0
                var j = i + 3
                while j < count {
                    var child = nodes[node].firstChild
                    var next: Int32 = -1
                    while child != -1 {
                        if nodes[Int(child)].byte == bytes[j] {
                            next = child
                            break
                        }
                        child = nodes[Int(child)].nextSibling
                    }
                    if next == -1 { break }
                    node = Int(next)
                    if nodes[node].classIndex >= 0 {
                        found.insert(Int(nodes[node].classIndex))
                    }
                    j += 1
                }
            }
            i += 1
        }
        return found.map { names[$0] }.sorted()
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

/// The objects of earlier builds, keyed per module by what the module read
/// from the rest of the program. A method-body edit changes only the module
/// of that class; a signature, layout or hierarchy change also changes the
/// metadata digest of the classes that depend on it. Anything this index
/// cannot prove unchanged is simply regenerated.
struct ModuleObjectIndex: Sendable {
    /// Valid prior object digests by module name.
    let objects: [String: String]
    /// Explainable reasons for modules whose object was not reused.
    let missReasons: [String: ModuleMissReason]
    private let file: URL
    private let globalKey: String
    private let moduleSources: [String: String]
    private let moduleSignatures: [String: String]
    private let metadata: [String: String]
    private let classNames: Set<String>
    private let prior: [String: [ModuleRecord]]
    private let symbolIndex: ClassSymbolIndex

    init?(
        cacheDir: String?, compiler: ObjectCompiler, codegen: CodegenContext,
        modules: [(name: String, methods: [MethodInfo], unsupported: [MethodInfo])], slots: [String: Int]?,
        reflected: Set<String>, reflection: ReflectionMode, missingMode: MissingClassesMode,
        requirements: ReflectionRequirements = [:], indexedNames: [String],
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
            "module-index-v7", programDigest, codegen.targetTriple, String(describing: reflection),
            String(describing: missingMode), String(codegen.makesProxies), String(codegen.recordsCoverage), String(codegen.usesJavaIR),
            String(!codegen.inlineBodies.isEmpty),
            String(codegen.hasHostResolverProvider),
            String(codegen.reflectionTablesForReflectedOnly),
            String(loopStripLength),
        ]
        func append(_ name: String, _ values: [String]) {
            parts += [name, String(values.count)] + values
        }
        append("compiler", compiler.identity(for: .ir))
        append("libraries", libraryDigests)
        let classes = codegen.hierarchy.classes
        append("class-names", classes.keys.sorted())
        // Which calls need no table depends on every class below the receiver's.
        append("superclasses", classes.sorted { $0.key < $1.key }.flatMap { [$0.key, $0.value.superClass ?? ""] })
        for module in modules {
            append("module", [module.name] + module.methods.flatMap { method in
                let ref = MethodRef(className: module.name, name: method.name, descriptor: method.descriptor)
                let isRequired = codegen.requiredMethods?.contains(ref) != false
                return [method.name, method.descriptor, String(isRequired)]
            })
            append("unsupported", module.unsupported.flatMap { [$0.name, $0.descriptor] })
        }
        append("indexed", indexedNames)
        append("clinits", codegen.clinits.sorted())
        append("enums", codegen.enumClasses.sorted())
        append("admitted", codegen.admittedClasses.sorted())
        append("assertions", codegen.assertionsAsDisabled.sorted())
        append("reflected", reflected.sorted())
        append("requirements", requirements.keys.map {
            cacheKey(parts: [$0.target.identity, $0.capability.rawValue])
        }.sorted())
        append("expression-methods", codegen.expressionMethods.sorted())
        append("expression-classes", codegen.expressionClasses.sorted())
        append("dead", codegen.deadInvokes.map {
            cacheKey(parts: [
                $0.caller.className, $0.caller.name, $0.caller.descriptor,
                $0.owner, $0.name, $0.descriptor, $0.conversion,
            ])
        }.sorted())
        func appendMethodSet(_ label: String, _ methods: Set<MethodRef>?) {
            let list = methods ?? []
            // Order-independent 128-bit set digest: XOR two deterministic
            // FNV-1a lanes per method, then frame count and lanes in one
            // SHA-256 digest. This avoids constructing a hash object per
            // method while keeping collisions negligible for cache keys.
            var lane1: UInt64 = 0
            var lane2: UInt64 = 0
            func mix(_ text: String) {
                var a: UInt64 = 0xcbf29ce484222325
                var b: UInt64 = 0x9e3779b97f4a7c15
                for byte in text.utf8 {
                    let value = UInt64(byte)
                    a = (a ^ value) &* 0x100000001b3
                    b = (b &+ value) &* 0x9e3779b185ebca87
                    b ^= b >> 29
                }
                a = (a ^ (b &* 0x9e3779b97f4a7c15))
                lane1 ^= a
                lane2 ^= b &+ (a >> 31)
            }
            for method in list {
                mix(method.className)
                mix(method.name)
                mix(method.descriptor)
            }
            var packed = [UInt8](repeating: 0, count: 16)
            for index in 0 ..< 8 {
                packed[index] = UInt8(truncatingIfNeeded: lane1 >> (index * 8))
                packed[8 + index] = UInt8(truncatingIfNeeded: lane2 >> (index * 8))
            }
            var digest = SHA256.Digest()
            updateCacheKeyPart(&digest, String(list.count))
            digest.update(packed)
            append(label, [digest.finalize()])
        }
        appendMethodSet("compiled", codegen.compiledMethods)
        appendMethodSet("hooked", codegen.hookedTargets)
        appendMethodSet("required", codegen.requiredMethods)
        append("vtable", codegen.vtableSlots.flatMap { [$0.name, $0.descriptor] })
        append(slots == nil ? "own slots" : "shared slots", (slots ?? [:]).sorted { $0.key < $1.key }.flatMap {
            [$0.key, String($0.value)]
        })
        for (name, bytes) in codegen.jdkData.sorted(by: { $0.key < $1.key }) {
            append("jdk-data", [name, SHA256.hex(bytes)])
        }
        let globalKey = cacheKey(parts: parts)
        self.globalKey = globalKey
        let directory = URL(fileURLWithPath: cacheDir, isDirectory: true)
            .appendingPathComponent("module-index", isDirectory: true)
            .appendingPathComponent("v2", isDirectory: true)
        file = directory.appendingPathComponent(globalKey + ".txt")

        // Structural digests of class metadata and of each class together
        // with its superclass and interface chains. Method code bytes are
        // deliberately left out: an edit inside a body is the module's own
        // source digest.
        var own: [String: String] = [:]
        own.reserveCapacity(classes.count)
        for (name, classFile) in classes {
            own[name] = Self.metadataDigest(classFile)
        }
        var memo: [String: String] = [:]
        var visiting = Set<String>()
        func recursive(_ name: String) -> String {
            if let hit = memo[name] { return hit }
            guard let classFile = classes[name] else { return "" }
            guard visiting.insert(name).inserted else { return own[name] ?? "" }
            defer { visiting.remove(name) }
            var parts = [own[name] ?? ""]
            if let superName = classFile.superClass { parts.append(recursive(superName)) }
            for interface in classFile.interfaces { parts.append(recursive(interface)) }
            let result = cacheKey(parts: parts)
            memo[name] = result
            return result
        }
        var metadata: [String: String] = [:]
        metadata.reserveCapacity(classes.count)
        for name in classes.keys {
            metadata[name] = recursive(name)
        }
        // A module depends on what it could inline of each method that it
        // calls, which its body decides, and on whether that method starts
        // with an entry check, which lets a loop that calls it leave out its poll.
        for (symbol, body) in codegen.inlineBodies {
            metadata[Self.inlineDependency(symbol)] =
                body.isEmpty ? (codegen.entryChecked.contains(symbol) ? "-checked" : "-") : cacheKey(parts: [body])
        }
        self.metadata = metadata

        var moduleSources: [String: String] = [:]
        var moduleSignatures: [String: String] = [:]
        var moduleSignaturesByName: [String: String] = [:]
        for module in modules {
            guard let classFile = classes[module.name], let source = classFile.sourceDigest else { return nil }
            moduleSources[module.name] = source
            var signatureParts: [String] = [module.name]
            for method in module.methods {
                let ref = MethodRef(className: module.name, name: method.name, descriptor: method.descriptor)
                if codegen.requiredMethods?.contains(ref) == false {
                    signatureParts.append("optional:\(method.name)\(method.descriptor)")
                } else {
                    signatureParts.append("required:\(method.name)\(method.descriptor)")
                }
            }
            for method in module.unsupported {
                signatureParts.append("unsupported:\(method.name)\(method.descriptor)")
            }
            signatureParts += codegen.stackObjects.signature(ofMethods: module.methods, in: module.name)
            let signature = cacheKey(parts: signatureParts)
            moduleSignatures[module.name] = signature
            moduleSignaturesByName[module.name] = signature
        }
        self.moduleSources = moduleSources
        self.moduleSignatures = moduleSignatures
        symbolIndex = ClassSymbolIndex(classNames: classes.keys)
        classNames = Set(classes.keys)

        // Read the prior file for this global context, if any.
        let prior = Self.read(file)
        self.prior = prior.records
        var candidates: [String: String] = [:]
        var reasons: [String: ModuleMissReason] = [:]
        if let oldMetadata = prior.metadata {
            var changed = Set<String>()
            for (name, digest) in metadata where oldMetadata[name] != digest { changed.insert(name) }
            for name in oldMetadata.keys where metadata[name] == nil { changed.insert(name) }
            for name in moduleSignaturesByName.keys {
                let records = prior.records[name] ?? []
                var matchedSource = false
                var matchedSignature = false
                for record in records {
                    let sameSource = record.sourceDigest == moduleSources[name]
                    let sameSignature = record.signature == moduleSignatures[name]
                    if sameSource { matchedSource = true }
                    if sameSignature { matchedSignature = true }
                    guard sameSource, sameSignature else { continue }
                    // Not the last build's metadata: a record can be from
                    // before an edit that was undone since.
                    guard ModuleRecord.digest(of: record.dependencies, in: metadata) == record.dependencyDigest
                    else { continue }
                    candidates[name] = record.objectDigest
                    break
                }
                guard candidates[name] == nil else { continue }
                if records.isEmpty {
                    reasons[name] = .newModule
                } else if records.contains(where: {
                    $0.sourceDigest == moduleSources[name] && $0.signature == moduleSignatures[name]
                }) {
                    reasons[name] = .dependencyChanged
                } else if matchedSource {
                    reasons[name] = .signatureChanged
                } else if matchedSignature {
                    reasons[name] = changed.contains(name) ? .metadataChanged : .bodyChanged
                } else {
                    reasons[name] = .sourceChanged
                }
            }
        } else {
            let reason: ModuleMissReason = prior.unreadable ? .unreadableIndex : .noPriorContext
            for name in moduleSignaturesByName.keys where candidates[name] == nil {
                reasons[name] = reason
            }
        }
        objects = candidates
        missReasons = reasons
    }

    /// Record the objects of modules that code generation ran for, keeping
    /// the prior records of modules whose objects were reused.
    func store(updates: [String: (digest: String, dependencies: [String])]) {
        var records = prior
        for name in moduleSources.keys {
            if let update = updates[name] {
                let dependencies = Array(Set(update.dependencies + [name])).sorted()
                // Without metadata for one, the record could never be used.
                guard let dependencyDigest = ModuleRecord.digest(of: dependencies, in: metadata) else { continue }
                let record = ModuleRecord(
                    sourceDigest: moduleSources[name]!,
                    signature: moduleSignatures[name]!,
                    objectDigest: update.digest,
                    dependencyDigest: dependencyDigest,
                    dependencies: dependencies)
                var list = records[name] ?? []
                if let index = list.firstIndex(where: {
                    $0.sourceDigest == record.sourceDigest && $0.signature == record.signature
                }) {
                    list[index] = record
                } else {
                    list.append(record)
                    if list.count > 16 { list.removeFirst(list.count - 16) }
                }
                records[name] = list
            }
        }
        guard !records.isEmpty else { return }
        var lines = ["v2\t" + globalKey]
        for (name, digest) in metadata.sorted(by: { $0.key < $1.key }) {
            lines.append("meta\t\(name)\t\(digest)")
        }
        for (name, list) in records.sorted(by: { $0.key < $1.key }) {
            for record in list {
                var fields = [
                    "mod", name, record.sourceDigest, record.signature, record.objectDigest, record.dependencyDigest,
                ]
                fields += record.dependencies
                lines.append(fields.joined(separator: "\t"))
            }
        }
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    /// What a module that calls `symbol` of another class depends on.
    static func inlineDependency(_ symbol: String) -> String {
        "inline " + symbol
    }

    /// The classes whose symbols appear in `text`, for the module's next key.
    func dependencies(in text: [UInt8]) -> [String] {
        symbolIndex.dependencies(in: text)
    }

    /// The loaded classes among those whose layout a module consulted. The
    /// layout of a class that is not loaded has no fields of its own, and
    /// loading it changes the global key; a name without metadata would only
    /// keep the record from ever being reused.
    func classDependencies(_ names: Set<String>) -> [String] {
        names.filter { classNames.contains($0) }.sorted()
    }

    private static func metadataDigest(_ file: ClassFile) -> String {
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
        var metadata: [String: String]?
        var unreadable = false
    }

    private static func read(_ file: URL) -> PriorIndex {
        let exists = FileManager.default.fileExists(atPath: file.path)
        guard let text = try? String(contentsOf: file, encoding: .utf8) else {
            return PriorIndex(unreadable: exists)
        }
        var result = PriorIndex()
        var finalMetadata: [String: String] = [:]
        var sawVersion = false
        var malformed = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard let kind = fields.first else { continue }
            if kind == "v2", fields.count == 2 {
                sawVersion = true
                continue
            }
            if kind == "meta", fields.count == 3 {
                finalMetadata[fields[1]] = fields[2]
            } else if kind == "mod", fields.count >= 6 {
                let record = ModuleRecord(
                    sourceDigest: fields[2], signature: fields[3], objectDigest: fields[4],
                    dependencyDigest: fields[5], dependencies: Array(fields.dropFirst(6)))
                result.records[fields[1], default: []].append(record)
            } else {
                malformed = true
            }
        }
        if !sawVersion || malformed || finalMetadata.isEmpty || result.records.isEmpty {
            // An empty or truncated file is a safe cache miss, never a hit.
            return PriorIndex(unreadable: true)
        }
        result.metadata = finalMetadata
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
