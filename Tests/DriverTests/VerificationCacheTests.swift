import Analysis
import ClassFile
import Foundation
import SpaceboundTestSupport
import Testing

@testable import Driver

@Suite("Verification artifact cache")
struct VerificationCacheTests {
    func sample(_ body: UInt8, superClass: String = "java/lang/Object") -> ClassFile {
        Asm().build(thisClass: "Sample", superClass: superClass, methods: [
            Asm.AsmMethod(access: 0x0009, name: "value", desc: "()I",
                          maxStack: 1, maxLocals: 0, code: [body, 0xAC], handlers: [])
        ])
    }

    @Test("Body edits retain type context but invalidate that class's verification")
    func contentIdentity() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("verify-cache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let a = sample(0x03)
        let b = sample(0x04)
        let h1 = ClassHierarchy(classes: ["Sample": a])
        let h2 = ClassHierarchy(classes: ["Sample": b])
        #expect(VerificationCache.hierarchyKey(h1) == VerificationCache.hierarchyKey(h2))
        #expect(a.sourceDigest != nil && b.sourceDigest != nil && a.sourceDigest != b.sourceDigest)
        let cache = try #require(VerificationCache(directory: root.path, hierarchy: h1))
        let aKey = try #require(cache.key(for: a))
        let bKey = try #require(cache.key(for: b))
        #expect(aKey != bKey)
        let changed = ClassHierarchy(classes: ["Sample": sample(0x03, superClass: "Different")])
        #expect(VerificationCache.hierarchyKey(changed) != VerificationCache.hierarchyKey(h1))
        let other = try #require(VerificationCache(directory: root.path, hierarchy: changed))
        #expect(other.key(for: a) != aKey)

        let method = try #require(a.methods.first)
        let ref = MethodRef(className: a.thisClass, name: method.name, descriptor: method.descriptor)
        let methodKey = VerificationCache.methodKey(ref)
        let analysis = try analyzeMethod(a, method, hierarchy: h1)
        var record = cache.load(aKey)
        #expect(record.analyses.isEmpty)
        record.analyses[methodKey] = analysis
        cache.store(record)
        let result = try #require(cache.load(aKey).analyses[methodKey])
        #expect(result.frames == analysis.frames)
        #expect(result.entryFrames == analysis.entryFrames)
        #expect(result.blocks.map(\.start) == analysis.blocks.map(\.start))
        #expect(cache.load(bKey).analyses.isEmpty)

        // Invalid cache records must be misses, not build failures.
        let path = root.appendingPathComponent("verification/\(aKey.prefix(2))/\(aKey.dropFirst(2)).plist")
        try Data([0, 1, 2]).write(to: path)
        #expect(cache.load(aKey).analyses.isEmpty)
    }
}
