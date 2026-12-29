import ClassFile
import Foundation
import Testing

@testable import Analysis

@Suite("Format collection cache")
struct FormatCollectionCacheTests {
    private func ref(_ name: String) -> MethodRef {
        MethodRef(className: "Main", name: name, descriptor: "()V")
    }

    @Test("Edits append a delta without rewriting the base format cache")
    func deltaAppend() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-format-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = dir.appendingPathComponent("summary.fmt")
        let delta = base.appendingPathExtension("delta")
        let empty = FormatCollection(sites: [], calls: [], unknown: false)

        let first = FormatCollectionCache(fileURL: base)
        first.store(empty, for: ref("a"), classDigest: "d1")
        first.saveIfDirty(to: base)
        #expect(FileManager.default.fileExists(atPath: base.path))
        #expect(!FileManager.default.fileExists(atPath: delta.path))
        let originalBase = try Data(contentsOf: base)

        let second = FormatCollectionCache(fileURL: base)
        #expect(second.collection(for: ref("a"), classDigest: "d1") != nil)
        second.store(empty, for: ref("b"), classDigest: "d2")
        second.saveIfDirty(to: base)
        #expect(try Data(contentsOf: base) == originalBase)
        #expect(FileManager.default.fileExists(atPath: delta.path))

        let third = FormatCollectionCache(fileURL: base)
        #expect(third.collection(for: ref("a"), classDigest: "d1") != nil)
        #expect(third.collection(for: ref("b"), classDigest: "d2") != nil)
        #expect(third.collection(for: ref("c"), classDigest: "d3") == nil)
    }

    @Test("A damaged delta is ignored and the base cache still loads")
    func corruptDelta() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-format-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = dir.appendingPathComponent("summary.fmt")
        let delta = base.appendingPathExtension("delta")
        let empty = FormatCollection(sites: [], calls: [], unknown: false)
        let first = FormatCollectionCache(fileURL: base)
        first.store(empty, for: ref("a"), classDigest: "d1")
        first.saveIfDirty(to: base)
        try "broken".write(to: delta, atomically: true, encoding: .utf8)
        let second = FormatCollectionCache(fileURL: base)
        #expect(second.collection(for: ref("a"), classDigest: "d1") != nil)
        #expect(second.collection(for: ref("b"), classDigest: "d2") == nil)
    }
}
