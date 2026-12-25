import Analysis
import Cache
import ClassFile
import Codegen
import Foundation

/// An index from a *complete* code generation snapshot to existing object
/// digests. This is deliberately conservative: a bytecode edit anywhere in
/// the loaded universe invalidates the shortcut, while resource-only edits
/// and a different output path can skip LLVM text generation. The regular
/// IR-content object cache still salvages unaffected objects after code edits.
/// Never use this with synthetic library metadata or inputs without an exact
/// source digest. Per-dependency codegen invalidation needs a separate proof.
struct ModuleObjectIndex: Sendable {
    private let directory: URL
    private let context: String

    init?(
        cacheDir: String?, compilerDigest: String?, compiler: ObjectCompiler, codegen: CodegenContext,
        slots: [String: Int]?, reflected: Set<String>, reflection: ReflectionMode,
        missingMode: MissingClassesMode, indexedNames: [String]
    ) {
        guard let cacheDir, let compilerDigest, codegen.libs.isEmpty else { return nil }
        var parts = [
            "module-index-v1", compilerDigest, compiler.targetTriple, String(describing: reflection),
            String(describing: missingMode), String(codegen.makesProxies)
        ]
        func append(_ name: String, _ values: [String]) {
            parts += [name, String(values.count)] + values
        }
        append("compiler", compiler.keyPrefix + compiler.optimizationFlags(for: .ir))
        for (name, cls) in codegen.hierarchy.classes.sorted(by: { $0.key < $1.key }) {
            guard let source = cls.sourceDigest else { return nil }
            append("class", [name, source])
        }
        append("indexed", indexedNames)
        append("clinits", codegen.clinits.sorted())
        append("enums", codegen.enumClasses.sorted())
        append("admitted", codegen.admittedClasses.sorted())
        append("assertions", codegen.assertionsAsDisabled.sorted())
        append("reflected", reflected.sorted())
        append("compiled", (codegen.compiledMethods ?? []).map {
            cacheKey(parts: [$0.className, $0.name, $0.descriptor])
        }.sorted())
        append("dead", codegen.deadInvokes.map {
            cacheKey(parts: [$0.caller.className, $0.caller.name, $0.caller.descriptor,
                             $0.owner, $0.name, $0.descriptor, $0.conversion])
        }.sorted())
        append("vtable", codegen.vtableSlots.map { cacheKey(parts: [$0.name, $0.descriptor]) })
        if let slots {
            append("shared", slots.keys.sorted().flatMap { [$0, String(slots[$0]!)] })
        } else {
            append("no-shared", [])
        }
        for (name, bytes) in codegen.jdkData.sorted(by: { $0.key < $1.key }) {
            append("jdk-data", [name, SHA256.hex(bytes)])
        }
        self.directory = URL(fileURLWithPath: cacheDir).appendingPathComponent("module-index", isDirectory: true)
        context = cacheKey(parts: parts)
    }

    func key(owner: String, orderedMethods: [MethodInfo]) -> String {
        cacheKey(parts: [context, owner] + orderedMethods.flatMap { [$0.name, $0.descriptor] })
    }

    private func path(_ key: String) -> URL {
        directory.appendingPathComponent(String(key.prefix(2)), isDirectory: true)
            .appendingPathComponent(String(key.dropFirst(2)) + ".txt")
    }

    func lookup(_ key: String) -> String? {
        let url = path(key)
        guard let digest = try? String(contentsOf: url, encoding: .utf8),
              digest.utf8.count == 64,
              digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return digest
    }

    func store(_ key: String, digest: String) {
        let url = path(key)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try digest.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            // The actual object cache is the authority; this index is optional.
        }
    }
}
