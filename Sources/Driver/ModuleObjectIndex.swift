import Analysis
import Cache
import ClassFile
import Codegen
import Foundation

/// One module's entry in the module object index.
private struct ModuleRecord: Sendable {
    var sourceDigest: String
    var signature: String
    var objectDigest: String
    var dependencies: [String]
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
            let prefix = Array("sb_".utf8) + Array(mangleComponent(name).utf8)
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

    func dependencies(in text: String) -> [String] {
        if let found = text.utf8.withContiguousStorageIfAvailable({ scan($0) }) { return found }
        let bytes = Array(text.utf8)
        return bytes.withUnsafeBufferPointer { scan($0) }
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

/// The objects of earlier builds, keyed per module by what the module read
/// from the rest of the program. A method-body edit changes only the module
/// of that class; a signature, layout or hierarchy change also changes the
/// metadata digest of the classes that depend on it. Anything this index
/// cannot prove unchanged is simply regenerated.
struct ModuleObjectIndex: Sendable {
    /// Valid prior object digests by module name.
    let objects: [String: String]
    private let file: URL
    private let globalKey: String
    private let moduleSources: [String: String]
    private let moduleSignatures: [String: String]
    private let metadata: [String: String]
    private let prior: [String: [ModuleRecord]]
    private let symbolIndex: ClassSymbolIndex

    init?(
        cacheDir: String?, compiler: ObjectCompiler, codegen: CodegenContext,
        modules: [(name: String, methods: [MethodInfo], unsupported: [MethodInfo])], slots: [String: Int]?,
        reflected: Set<String>, reflection: ReflectionMode, missingMode: MissingClassesMode,
        requirements: ReflectionRequirements = [:], indexedNames: [String]
    ) {
        // A library has only the names of its methods, not their code.
        guard let cacheDir, codegen.libs.isEmpty, let executable = Bundle.main.executablePath,
            let program = try? Data(contentsOf: URL(fileURLWithPath: executable), options: .mappedIfSafe)
        else { return nil }
        var programDigest = SHA256.Digest()
        program.withUnsafeBytes { programDigest.update($0) }
        var parts = [
            "module-index-v2", programDigest.finalize(), codegen.targetTriple, String(describing: reflection),
            String(describing: missingMode), String(codegen.makesProxies), String(codegen.recordsCoverage), String(codegen.usesJavaIR),
            String(!codegen.inlineBodies.isEmpty),
            String(codegen.hasHostResolverProvider),
            String(codegen.reflectionTablesForReflectedOnly),
        ]
        func append(_ name: String, _ values: [String]) {
            parts += [name, String(values.count)] + values
        }
        append("compiler", compiler.keyPrefix + compiler.optimizationFlags(for: .ir))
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
        append("compiled", (codegen.compiledMethods ?? []).map {
            cacheKey(parts: [$0.className, $0.name, $0.descriptor])
        }.sorted())
        append("required", (codegen.requiredMethods ?? []).map {
            cacheKey(parts: [$0.className, $0.name, $0.descriptor])
        }.sorted())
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
        // calls, which its body decides.
        for (symbol, body) in codegen.inlineBodies {
            metadata[Self.inlineDependency(symbol)] = body.isEmpty ? "-" : cacheKey(parts: [body])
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

        // Read the prior file for this global context, if any.
        let prior = Self.read(file)
        self.prior = prior.records
        var candidates: [String: String] = [:]
        if let oldMetadata = prior.metadata {
            var changed = Set<String>()
            for (name, digest) in metadata where oldMetadata[name] != digest { changed.insert(name) }
            for name in oldMetadata.keys where metadata[name] == nil { changed.insert(name) }
            for name in moduleSignaturesByName.keys {
                for record in prior.records[name] ?? []
                where record.sourceDigest == moduleSources[name]
                    && record.signature == moduleSignatures[name]
                {
                    if record.dependencies.contains(where: { changed.contains($0) || metadata[$0] == nil }) {
                        continue
                    }
                    candidates[name] = record.objectDigest
                    break
                }
            }
        }
        objects = candidates
    }

    /// Record the objects of modules that code generation ran for, keeping
    /// the prior records of modules whose objects were reused.
    func store(updates: [String: (digest: String, dependencies: [String])]) {
        var records = prior
        for name in moduleSources.keys {
            if let update = updates[name] {
                let record = ModuleRecord(
                    sourceDigest: moduleSources[name]!,
                    signature: moduleSignatures[name]!,
                    objectDigest: update.digest,
                    dependencies: Array(Set(update.dependencies + [name])).sorted())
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
                var fields = ["mod", name, record.sourceDigest, record.signature, record.objectDigest]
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
    func dependencies(in text: String) -> [String] {
        symbolIndex.dependencies(in: text)
    }

    private static func metadataDigest(_ file: ClassFile) -> String {
        var digest = SHA256.Digest()
        func add(_ text: String) {
            digest.update("\(text.utf8.count):")
            digest.update(text)
        }
        func add(_ number: Int) { add(String(number)) }
        func add(_ bytes: Data) {
            add(String(bytes.count))
            bytes.withUnsafeBytes { digest.update($0) }
        }
        add(file.thisClass)
        add(file.superClass ?? "")
        add(Int(file.accessFlags))
        for interface in file.interfaces { add(interface) }
        for field in file.fields {
            add(field.name)
            add(field.descriptor)
            add(Int(field.accessFlags))
            for attribute in field.attributes {
                add(attribute.name)
                add(attribute.data)
            }
        }
        for method in file.methods {
            add(method.name)
            add(method.descriptor)
            add(Int(method.accessFlags))
            add(method.code != nil ? "code" : "no-code")
            for attribute in method.attributes where attribute.name != "Code" {
                add(attribute.name)
                add(attribute.data)
            }
        }
        for attribute in file.attributes {
            add(attribute.name)
            add(attribute.data)
        }
        return digest.finalize()
    }

    private struct PriorIndex {
        var records: [String: [ModuleRecord]] = [:]
        var metadata: [String: String]?
    }

    private static func read(_ file: URL) -> PriorIndex {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return PriorIndex() }
        var result = PriorIndex()
        var finalMetadata: [String: String] = [:]
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard let kind = fields.first else { continue }
            if kind == "meta", fields.count == 3 {
                finalMetadata[fields[1]] = fields[2]
            } else if kind == "mod", fields.count >= 5 {
                let record = ModuleRecord(
                    sourceDigest: fields[2], signature: fields[3], objectDigest: fields[4],
                    dependencies: Array(fields.dropFirst(5)))
                result.records[fields[1], default: []].append(record)
            }
        }
        if !finalMetadata.isEmpty { result.metadata = finalMetadata }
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
