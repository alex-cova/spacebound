import Analysis
import Cache
import ClassFile
import Codegen
import Foundation

/// The objects of an earlier build that gave code generation exactly the same
/// input. A build that finds them does not generate LLVM IR.
///
/// The key covers the whole build, not one class: the code of a class can
/// depend on any other class through its vtable, layout and reflection. Any
/// changed class therefore misses, and the object cache, which is keyed on
/// the IR, still finds what did not change. What hits is a build to another
/// output, with other resources, or of sources that are back in an earlier
/// state.
struct ModuleObjectIndex: Sendable {
    /// Digests of the objects, in the order of the modules.
    let objects: [String]?
    private let file: URL

    /// Nil if a part of the input has no digest. `modules` has the methods of
    /// each module in the order in which it defines them, and those that only
    /// throw because Spacebound cannot compile them. A new input of code
    /// generation, such as a property of `CodegenContext`, belongs in the key.
    init?(
        cacheDir: String?, compiler: ObjectCompiler, codegen: CodegenContext,
        modules: [(name: String, methods: [MethodInfo], unsupported: [MethodInfo])], slots: [String: Int]?, reflected: Set<String>,
        reflection: ReflectionMode, missingMode: MissingClassesMode, indexedNames: [String]
    ) {
        // A library has only the names of its methods, not their code.
        guard let cacheDir, codegen.libs.isEmpty, let executable = Bundle.main.executablePath,
            let program = try? Data(contentsOf: URL(fileURLWithPath: executable), options: .mappedIfSafe)
        else { return nil }
        var programDigest = SHA256.Digest()
        program.withUnsafeBytes { programDigest.update($0) }
        var parts = [
            "module-index-v1", programDigest.finalize(), codegen.targetTriple, String(describing: reflection),
            String(describing: missingMode), String(codegen.makesProxies), String(codegen.recordsCoverage),
        ]
        func append(_ name: String, _ values: [String]) {
            parts += [name, String(values.count)] + values
        }
        append("compiler", compiler.keyPrefix + compiler.optimizationFlags(for: .ir))
        for (name, classFile) in codegen.hierarchy.classes.sorted(by: { $0.key < $1.key }) {
            guard let source = classFile.sourceDigest else { return nil }
            append("class", [name, source])
        }
        // These are also the `compiledMethods` of the context.
        for module in modules {
            // One that is not required throws if code generation fails for it.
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
        append("expression-methods", codegen.expressionMethods.sorted())
        append("expression-classes", codegen.expressionClasses.sorted())
        append("dead", codegen.deadInvokes.map {
            cacheKey(parts: [
                $0.caller.className, $0.caller.name, $0.caller.descriptor,
                $0.owner, $0.name, $0.descriptor, $0.conversion,
            ])
        }.sorted())
        append("vtable", codegen.vtableSlots.flatMap { [$0.name, $0.descriptor] })
        append(slots == nil ? "own slots" : "shared slots", (slots ?? [:]).sorted { $0.key < $1.key }.flatMap {
            [$0.key, String($0.value)]
        })
        for (name, bytes) in codegen.jdkData.sorted(by: { $0.key < $1.key }) {
            append("jdk-data", [name, SHA256.hex(bytes)])
        }
        file = URL(fileURLWithPath: cacheDir, isDirectory: true)
            .appendingPathComponent("module-index", isDirectory: true)
            .appendingPathComponent(cacheKey(parts: parts) + ".txt")
        objects = Self.load(file, count: modules.count)
    }

    static func load(_ file: URL, count: Int) -> [String]? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let digests = text.split(separator: "\n").map(String.init)
        guard digests.count == count,
            digests.allSatisfy({ digest in
                digest.utf8.count == 64
                    && digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
            })
        else { return nil }
        // `prune` removes what was not used for the longest time.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return digests
    }

    /// Without the file the next build only takes longer.
    func store(_ digests: [String]) {
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? (digests.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}
