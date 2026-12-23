import Foundation
import Testing

@testable import Cache

@Suite("SHA-256")
struct SHA256Tests {
    @Test("NIST vectors")
    func vectors() {
        // Cross-checked against OpenSSL via Python hashlib.
        #expect(SHA256.hex("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(
            SHA256.hex("abc")
                == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(
            SHA256.hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")
                == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
    }

    @Test("Incremental digest matches one-shot hex")
    func incremental() {
        let parts = ["module one", "module\ntwo", String(repeating: "x", count: 200)]
        let joined = parts.joined(separator: "\n")
        var digest = SHA256.Digest()
        for (index, part) in parts.enumerated() {
            if index > 0 {
                digest.update("\n")
            }
            digest.update(part)
        }
        #expect(digest.finalize() == SHA256.hex(joined))
    }

    @Test("Keys separate ambiguous part boundaries")
    func keyFraming() {
        #expect(cacheKey(parts: ["ab", "c"]) != cacheKey(parts: ["a", "bc"]))
        #expect(cacheKey(parts: ["x"]) == cacheKey(parts: ["x"]))
        #expect(cacheKey(parts: ["x"]) != cacheKey(parts: ["y"]))
    }
}

@Suite("Object cache")
struct ObjectCacheTests {
    @Test("Store, lookup, and fetch round-trip")
    func roundTrip() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-cache-test-\(UUID().uuidString)").path
        let cache = try ObjectCache(dir: dir)
        let key = cacheKey(parts: ["module", "target", "v1"])
        #expect(cache.lookup(key: key) == nil)
        let src = URL(fileURLWithPath: dir + "-src.o")
        try Data([1, 2, 3, 4]).write(to: URL(fileURLWithPath: src.path))
        try cache.store(object: src, key: key)
        #expect(cache.lookup(key: key) != nil)
        let dst = URL(fileURLWithPath: dir + "-dst.o")
        try cache.fetch(key: key, to: dst)
        #expect(try Data(contentsOf: dst) == Data([1, 2, 3, 4]))
        try FileManager.default.removeItem(atPath: dir)
    }
}
