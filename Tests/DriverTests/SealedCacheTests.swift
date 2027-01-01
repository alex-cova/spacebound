import Cache
import Foundation
import Testing

@testable import Driver

@Suite("Damaged cache files")
struct SealedCacheTests {
    private let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sealed-\(UUID().uuidString)")

    /// Change the first place of `text` in a file, which stays well formed.
    private func damage(_ file: URL, _ text: String, _ other: String) throws {
        var bytes = try Data(contentsOf: file)
        let range = try #require(bytes.range(of: Data(text.utf8)))
        bytes.replaceSubrange(range, with: Data(other.utf8))
        try bytes.write(to: file)
    }

    @Test("A layout with a changed number is a miss")
    func layout() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let data = LayoutCacheData(
            slots: [("run", "()V")], sharedSlots: ["run\n()V": 7], enumClasses: ["a/E"])
        LayoutCache.store(data, cacheDir: root.path, key: "k")
        #expect(LayoutCache.load(cacheDir: root.path, key: "k")?.sharedSlots == data.sharedSlots)
        try damage(root.appendingPathComponent("layout/v1/k.txt"), "\t7", "\t8")
        #expect(LayoutCache.load(cacheDir: root.path, key: "k") == nil)
    }

    @Test("A stored layout counts towards the size limit of the cache")
    func usage() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = try ObjectCache(dir: root.path)
        // The first look at the size makes the count.
        cache.prune()
        func counted() throws -> Int {
            let text = try String(contentsOf: root.appendingPathComponent("objects/.usage-all"), encoding: .utf8)
            return try #require(Int(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        let before = try counted()
        let data = LayoutCacheData(slots: [("run", "()V")], sharedSlots: nil, enumClasses: [])
        LayoutCache.store(data, cacheDir: root.path, key: "k", usage: cache)
        let size = try Data(contentsOf: root.appendingPathComponent("layout/v1/k.txt")).count
        #expect(try counted() == before + size)
        LayoutCache.store(data, cacheDir: root.path, key: "k", usage: cache)
        #expect(try counted() == before + size)
    }

    @Test("A changed digest in the digest cache is read again")
    func digests() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let input = root.appendingPathComponent("input")
        try Data("input".utf8).write(to: input)
        let cache = DigestCache(cacheDir: root.path, key: ["k"], settling: 0)
        let digest = try #require(cache.digest(of: input.path))
        cache.save()
        let builds = root.appendingPathComponent("builds")
        let file = builds.appendingPathComponent(try #require(
            try FileManager.default.contentsOfDirectory(atPath: builds.path).first))
        try damage(file, digest, String(repeating: "0", count: 64))
        let next = DigestCache(cacheDir: root.path, key: ["k"], settling: 0)
        #expect(next.digest(of: input.path) == digest)
    }
}
