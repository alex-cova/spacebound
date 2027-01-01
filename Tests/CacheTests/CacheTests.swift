import Foundation
import Testing

@testable import Cache
@testable import Hashing

@Suite("SHA-256")
struct SHA256Tests {
    @Test("Padding is right for every length around a block")
    func lengths() {
        // The digest of the digests of 0 to 199 bytes, from Python's hashlib.
        let all = (0 ..< 200).map { SHA256.hex((0 ..< $0).map { UInt8($0) }) }.joined()
        #expect(SHA256.hex(all) == "7a38a844c9e159de39f0862ee2e28569a8250831150a3fbf0a59c001129b2fb2")
    }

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

    @Test("The other digest, with and without the processor, gives the same bytes")
    func portable() {
        let data = (0 ..< 300_000).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) }
        // Around the blocks, and far past the buffer that files are read into.
        for length in [0, 1, 55, 56, 63, 64, 65, 127, 128, 129, 1000, 4096, 262_145, 299_997] {
            for accelerate in [false, true] {
                // Not aligned, and in pieces that split blocks.
                var digest = SHA256.PortableDigest(accelerate: accelerate)
                data.withUnsafeBytes { bytes in
                    var start = 3
                    var step = 1
                    while start < 3 + length {
                        let count = min(step, 3 + length - start)
                        digest.update(UnsafeRawBufferPointer(rebasing: bytes[start ..< start + count]))
                        start += count
                        step = step * 3 + 1
                    }
                }
                #expect(digest.finalize() == SHA256.hex(Array(data[3 ..< 3 + length])))
            }
        }
    }

    @Test("A file has the digest of its bytes")
    func file() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("spacebound-sha-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(SHA256.hex(fileAt: url.path) == nil)
        for length in [0, 1, 262_144, 262_145, 700_001] {
            let data = (0 ..< length).map { UInt8(truncatingIfNeeded: $0 &* 7) }
            try Data(data).write(to: url)
            let found = try #require(SHA256.hex(fileAt: url.path))
            #expect(found.digest == SHA256.hex(data))
            #expect(found.size == length)
        }
        #expect(SHA256.hex(fileAt: url.deletingLastPathComponent().path) == nil)
    }

    @Test("Keys separate ambiguous part boundaries")
    func keyFraming() {
        #expect(cacheKey(parts: ["ab", "c"]) != cacheKey(parts: ["a", "bc"]))
        #expect(cacheKey(parts: ["x"]) == cacheKey(parts: ["x"]))
        #expect(cacheKey(parts: ["x"]) != cacheKey(parts: ["y"]))
        #expect(
            cacheKey(parts: ["ab", "c"])
                == "e45c872a8561b073078255341cbfc8e35b3ac2f363fc6f34d7b962b2734b42fe")
        var digest = SHA256.Digest()
        updateCacheKey(&digest, parts: ["ab", "c"])
        #expect(digest.finalize() == cacheKey(parts: ["ab", "c"]))
    }
}

@Suite("Sealed files")
struct SealedTests {
    @Test("Writing what a file holds leaves the file, and a damaged one is written again")
    func replace() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("spacebound-sealed-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        func identity() -> UInt64 {
            var info = stat()
            #expect(stat(url.path, &info) == 0)
            return UInt64(info.st_ino)
        }
        #expect(try Sealed.write("abc", to: url) == 67)
        let first = identity()
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: url.path)
        #expect(try Sealed.write("abc", to: url) == 0)
        #expect(identity() == first)
        let used = try #require(
            FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)
        #expect(used.timeIntervalSinceNow > -60)
        // Of the same size and with the same end, but not as it was written.
        var damaged = try Data(contentsOf: url)
        damaged[0] ^= 1
        try damaged.write(to: url)
        #expect(Sealed.text(of: url) == nil)
        #expect(try Sealed.write("abc", to: url) == 0)
        #expect(Sealed.text(of: url) == "abc")
        #expect(try Sealed.write("abcdef", to: url) == 3)
        #expect(try Sealed.write("a", to: url) == -5)
    }
}

@Suite("Object cache")
struct ObjectCacheTests {
    private func withCache(_ body: (ObjectCache, URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-cache-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(try ObjectCache(dir: dir.appendingPathComponent("cache").path), dir)
    }

    private func store(_ bytes: [UInt8], key: String, in cache: ObjectCache, _ dir: URL) throws {
        let source = dir.appendingPathComponent("source.o")
        try? FileManager.default.removeItem(at: source)
        try Data(bytes).write(to: source)
        try cache.store(object: source, key: key)
    }

    @Test("Storing a key again replaces the object and leaves no other files")
    func storeTwice() throws {
        try withCache { cache, dir in
            let key = cacheKey(parts: ["k"])
            try store([1], key: key, in: cache, dir)
            try store([2, 3], key: key, in: cache, dir)
            // The same file twice: both are links to it.
            try cache.store(object: dir.appendingPathComponent("source.o"), key: key)
            let entry = cache.path(forKey: key)
            #expect(try Data(contentsOf: entry) == Data([2, 3]))
            #expect(
                try FileManager.default.contentsOfDirectory(atPath: entry.deletingLastPathComponent().path).sorted()
                    == [entry.lastPathComponent, cache.digestPath(forKey: key).lastPathComponent].sorted())
        }
    }

    @Test("An empty object is a miss")
    func emptyObject() throws {
        try withCache { cache, dir in
            let key = cacheKey(parts: ["k"])
            try store([], key: key, in: cache, dir)
            #expect(cache.lookup(key: key) == nil)
        }
    }

    @Test("An object changed in place is a miss, and is removed")
    func damagedObject() throws {
        try withCache { cache, dir in
            let key = cacheKey(parts: ["k"])
            try store([1, 2, 3, 4], key: key, in: cache, dir)
            let entry = cache.path(forKey: key)
            // The same size, as an edit of a string in the object would be.
            chmod(entry.path, 0o644)
            try Data([1, 2, 9, 4]).write(to: entry)
            let used = dir.appendingPathComponent("used.o")
            #expect(throws: CacheError.self) { try cache.fetch(key: key, to: used) }
            #expect(!FileManager.default.fileExists(atPath: used.path))
            #expect(!FileManager.default.fileExists(atPath: entry.path))
            #expect(cache.lookup(key: key) == nil)
            // Stored again, it is good.
            try store([1, 2, 3, 4], key: key, in: cache, dir)
            try cache.fetch(key: key, to: used)
            #expect(try Data(contentsOf: used) == Data([1, 2, 3, 4]))
        }
    }

    @Test("A verified object is the one stored; a damaged entry is removed")
    func verified() throws {
        try withCache { cache, dir in
            let key = cacheKey(parts: ["k"])
            #expect(cache.verifiedObject(key: key) == nil)
            try store([1, 2, 3], key: key, in: cache, dir)
            #expect(cache.verifiedObject(key: key)?.path == cache.path(forKey: key).path)
            let entry = cache.path(forKey: key)
            let digest = cache.digestPath(forKey: key)
            let good = try Data(contentsOf: digest)
            // An object or a digest that was changed, cut short or made longer.
            for (object, stored) in [
                (Data([1, 9, 3]), good), (Data([1, 2]), good), (Data([1, 2, 3]), good.dropLast()),
                (Data([1, 2, 3]), good + Data([10])), (Data([1, 2, 3]), Data()),
            ] {
                try store([1, 2, 3], key: key, in: cache, dir)
                chmod(entry.path, 0o644)
                try object.write(to: entry)
                try Data(stored).write(to: digest)
                #expect(cache.verifiedObject(key: key) == nil)
                #expect(!FileManager.default.fileExists(atPath: entry.path))
                #expect(!FileManager.default.fileExists(atPath: digest.path))
            }
            // An empty object and one without a digest are misses that stay.
            try store([], key: key, in: cache, dir)
            #expect(cache.verifiedObject(key: key) == nil)
            #expect(FileManager.default.fileExists(atPath: entry.path))
            try store([1], key: key, in: cache, dir)
            unlink(digest.path)
            #expect(cache.verifiedObject(key: key) == nil)
            #expect(FileManager.default.fileExists(atPath: entry.path))
        }
    }

    @Test("An object without its digest is a miss")
    func objectWithoutDigest() throws {
        try withCache { cache, dir in
            let key = cacheKey(parts: ["k"])
            try store([5], key: key, in: cache, dir)
            #expect(cache.lookup(key: key) != nil)
            unlink(cache.digestPath(forKey: key).path)
            #expect(cache.lookup(key: key) == nil)
        }
    }

    @Test("Entries are read-only, and neither the stored nor the fetched file is the entry")
    func entriesAreSeparateFiles() throws {
        try withCache { cache, dir in
            let key = cacheKey(parts: ["k"])
            try store([7, 7], key: key, in: cache, dir)
            let entry = cache.path(forKey: key)
            var info = stat()
            #expect(stat(entry.path, &info) == 0 && info.st_mode & 0o222 == 0)
            #if canImport(Darwin)
            let used = dir.appendingPathComponent("used.o")
            try cache.fetch(key: key, to: used)
            #expect(stat(entry.path, &info) == 0 && info.st_nlink == 1)
            // The build's own object can still change without changing the entry.
            try Data([8]).write(to: dir.appendingPathComponent("source.o"))
            #expect(try Data(contentsOf: entry) == Data([7, 7]))
            #endif
        }
    }

    @Test("Pruning removes what was unused for longest, but nothing recent")
    func prune() throws {
        try withCache { cache, dir in
            let keys = (0 ..< 4).map { cacheKey(parts: ["\($0)"]) }
            let now = Date()
            // 0 is the oldest; 3 was used a minute ago.
            for (key, hours) in zip(keys, [40.0, 30, 20, 0]) {
                try store(Array(repeating: 7, count: 100), key: key, in: cache, dir)
                try FileManager.default.setAttributes(
                    [.modificationDate: now.addingTimeInterval(-hours * 3600 - 60)],
                    ofItemAtPath: cache.path(forKey: key).path)
            }
            func present() -> [Bool] { keys.map { cache.lookup(key: $0) != nil } }
            cache.prune(limit: 400, now: now)
            #expect(present() == [true, true, true, true])
            // Using the oldest one makes it the newest.
            try cache.fetch(key: keys[0], to: dir.appendingPathComponent("used.o"))
            cache.prune(limit: 300, now: now)
            #expect(present() == [true, false, false, true])
            // The digests of the removed objects went with them.
            #expect(!FileManager.default.fileExists(atPath: cache.digestPath(forKey: keys[1]).path))
            #expect(FileManager.default.fileExists(atPath: cache.digestPath(forKey: keys[0]).path))
            cache.prune(limit: 0, now: now)
            #expect(present() == [true, false, false, true])
        }
    }

    @Test("Pruning removes reachability summaries with their sidecars, and layouts")
    func pruneAnalysisCaches() throws {
        try withCache { cache, dir in
            let now = Date()
            func write(_ path: String, hours: Double) throws -> URL {
                let url = cache.dir.appendingPathComponent(path)
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(repeating: 7, count: 100).write(to: url)
                try FileManager.default.setAttributes(
                    [.modificationDate: now.addingTimeInterval(-hours * 3600)], ofItemAtPath: url.path)
                return url
            }
            // The base of `used` is old, but its delta was written lately.
            let used = try [
                write("reachability/summaries/used.bin", hours: 50),
                write("reachability/summaries/used.bin.delta", hours: 2),
            ]
            let unused = try [
                write("reachability/summaries/unused.bin", hours: 40),
                write("reachability/summaries/unused.fmt", hours: 40),
                write("layout/v1/unused.txt", hours: 30),
            ]
            cache.prune(limit: 300, now: now)
            #expect(used.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
            #expect(unused.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        }
    }

    @Test("A new cache is marked; one with other files is not, and is never pruned")
    func marker() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("spacebound-marker-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let fresh = try ObjectCache(dir: root.appendingPathComponent("fresh").path)
        #expect(CacheMarker.isMarked(fresh.dir.path))
        let project = root.appendingPathComponent("project")
        try files.createDirectory(at: project.appendingPathComponent("builds"), withIntermediateDirectories: true)
        let script = project.appendingPathComponent("builds/release.sh")
        try Data("precious".utf8).write(to: script)
        try files.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-90 * 24 * 3600)], ofItemAtPath: script.path)
        let used = try ObjectCache(dir: project.path)
        #expect(!CacheMarker.isMarked(project.path))
        #expect(CacheMarker.foreignEntries(project.path).isEmpty == false)
        used.prune(limit: 0)
        #expect(files.fileExists(atPath: script.path))
    }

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
