import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Content-addressed store for compiled objects. Keys embed every input
/// that affects the object (module text or source, target triple, Clang
/// version, Spacebound version and runtime ABI), so a hit is always valid and
/// no index is needed. `prune` keeps the size bounded, and `spacebound clean`
/// wipes the directory.
///
/// Objects go in and out as hard links where the file system allows it, so
/// nothing may write to a stored or fetched object in place.
public struct ObjectCache: Sendable {
    public let dir: URL
    private let objects: String

    public init(dir: String) throws {
        let root = URL(fileURLWithPath: dir)
        objects = root.path + "/objects"
        do {
            try FileManager.default.createDirectory(atPath: objects, withIntermediateDirectories: true)
        } catch {
            throw CacheError.io("cannot create cache dir \(dir): \(error)")
        }
        self.dir = root
    }

    /// Two-level fan-out keeps directory listings small.
    public func path(forKey key: String) -> URL {
        URL(fileURLWithPath: "\(objects)/\(key.prefix(2))/\(key.dropFirst(2)).o")
    }

    /// An empty file is what a crash of the machine can leave of an entry.
    public func lookup(key: String) -> URL? {
        let url = path(forKey: key)
        var info = stat()
        return stat(url.path, &info) == 0 && info.st_size > 0 ? url : nil
    }

    /// Atomically publish `object` under `key` (same content races safely:
    /// keys determine content, so last-writer-wins is exact).
    public func store(object: URL, key: String) throws {
        let target = path(forKey: key)
        let parent = target.deletingLastPathComponent()
        let temporary = parent.appendingPathComponent("tmp-\(UUID().uuidString).o")
        func linked() -> Bool { link(object.path, temporary.path) == 0 }
        do {
            // Most objects go into an existing fan-out directory. Avoid a
            // createDirectory call per object; create it only on ENOENT.
            if !linked() {
                try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
                if !linked() {
                    try FileManager.default.copyItem(at: object, to: temporary)
                }
            }
            // Replaces an entry that another build just stored.
            guard rename(temporary.path, target.path) == 0 else {
                throw CacheError.io(String(cString: strerror(errno)))
            }
            // If both names were links to one file, `rename` leaves both.
            unlink(temporary.path)
        } catch {
            unlink(temporary.path)
            throw CacheError.io("cannot store \(key): \(error)")
        }
    }

    /// Record that a cached object was used, for prune's LRU.
    public func touch(_ url: URL) {
        utimes(url.path, nil)
    }

    /// Put a cached object at `dst` (overwriting a stale temp file).
    public func fetch(key: String, to dst: URL) throws {
        guard let src = lookup(key: key) else {
            throw CacheError.io("cache miss for \(key)")
        }
        do {
            unlink(dst.path)
            try linkOrCopy(src, to: dst)
        } catch {
            throw CacheError.io("cannot fetch \(key): \(error)")
        }
        // `prune` removes what was not used for the longest time.
        utimes(src.path, nil)
    }

    private func linkOrCopy(_ source: URL, to target: URL) throws {
        if link(source.path, target.path) != 0 {
            try FileManager.default.copyItem(at: source, to: target)
        }
    }

    /// Remove the entries that were not used for the longest time if the
    /// cache is larger than `limit` bytes, and what builds recorded about
    /// outputs a month ago. Entries of the last hour stay, because a build
    /// may be using them.
    public func prune(limit: Int = 5 << 30, now: Date = Date()) {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        func files(in directory: String) -> [(url: URL, size: Int, used: Date)] {
            let all = FileManager.default.enumerator(
                at: dir.appendingPathComponent(directory), includingPropertiesForKeys: Array(keys))
            return (all?.compactMap { $0 as? URL } ?? []).compactMap { url in
                guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
                    let size = values.fileSize, let used = values.contentModificationDate
                else { return nil }
                return (url, size, used)
            }
        }
        for record in files(in: "links") + files(in: "builds")
        where now.timeIntervalSince(record.used) > 30 * 24 * 3600 {
            try? FileManager.default.removeItem(at: record.url)
        }
        let entries = files(in: "objects") + files(in: "module-index")
        var size = entries.reduce(0) { $0 + $1.size }
        guard size > limit else { return }
        // Some room, so that the next build does not have to do this again.
        for entry in entries.sorted(by: { $0.used < $1.used }) {
            if size <= limit / 5 * 4 || now.timeIntervalSince(entry.used) < 3600 { break }
            try? FileManager.default.removeItem(at: entry.url)
            size -= entry.size
        }
    }
}

/// A length-prefixed part of a cache key. Decimal digits are written straight
/// into a small stack buffer instead of allocating a String per part.
public func updateCacheKeyPart(_ digest: inout SHA256.Digest, _ part: String) {
    let count = part.utf8.count
    withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 25) { buffer in
        var position = 24
        var value = count
        if value == 0 {
            position -= 1
            buffer[position] = 48
        } else {
            while value > 0 {
                position -= 1
                buffer[position] = UInt8(48 + value % 10)
                value /= 10
            }
        }
        buffer[24] = 58 // ':'
        digest.update(UnsafeRawBufferPointer(
            start: buffer.baseAddress!.advanced(by: position), count: 25 - position))
    }
    digest.update(part)
    digest.update("\n")
}

public func updateCacheKey(_ digest: inout SHA256.Digest, parts: [String]) {
    for part in parts { updateCacheKeyPart(&digest, part) }
}

/// Length-prefixed key over the ordered parts: no ambiguity from
/// concatenation, no dependence on part contents.
public func cacheKey(parts: [String]) -> String {
    var digest = SHA256.Digest()
    updateCacheKey(&digest, parts: parts)
    return digest.finalize()
}

public enum CacheError: Error, Sendable, CustomStringConvertible {
    case io(String)

    public var description: String {
        switch self {
        case .io(let message): return message
        }
    }
}
