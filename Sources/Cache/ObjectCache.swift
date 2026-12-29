import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Content-addressed store for compiled objects. Keys embed every input
/// that affects the object (module text or source, target triple, Clang
/// version, Spacebound version and runtime ABI), so an entry that is what was
/// stored is always valid and no index is needed. `prune` keeps the size
/// bounded, and `spacebound clean` wipes the directory.
///
/// Next to each object is the SHA-256 of its bytes. `fetch` checks it on
/// the copy that the build gets, and an entry that differs, because a disk
/// or another program changed it, is a miss and is removed. Entries are
/// read-only. On macOS a fetch is a copy-on-write clone, so a build's file
/// never is the entry; elsewhere it is a hard link where the file system
/// allows it.
public struct ObjectCache: Sendable {
    public let dir: URL
    private let objects: String

    public init(dir: String) throws {
        let root = URL(fileURLWithPath: dir)
        objects = root.path + "/objects"
        if !CacheMarker.adopt(root.path) {
            let found = CacheMarker.foreignEntries(root.path).joined(separator: ", ")
            FileHandle.standardError.write(Data((
                "spacebound: warning: \(root.path) has no \(CacheMarker.fileName) and holds files that are not "
                    + "from a build (\(found)); builds use it as a cache but never remove anything from it\n").utf8))
        }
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

    /// Where the digest of the object of `key` is.
    func digestPath(forKey key: String) -> URL {
        URL(fileURLWithPath: "\(objects)/\(key.prefix(2))/\(key.dropFirst(2)).sha256")
    }

    /// An empty file is what a crash of the machine can leave of an entry, and
    /// an object without its digest cannot be checked.
    public func lookup(key: String) -> URL? {
        let url = path(forKey: key)
        var info = stat()
        guard stat(url.path, &info) == 0, info.st_size > 0, access(digestPath(forKey: key).path, R_OK) == 0
        else { return nil }
        return url
    }

    /// Atomically publish `object` under `key` (same content races safely:
    /// keys determine content, so last-writer-wins is exact). The digest
    /// goes first, so an object never is there without it.
    public func store(object: URL, key: String) throws {
        let target = path(forKey: key)
        let parent = target.deletingLastPathComponent()
        let temporary = parent.appendingPathComponent("tmp-\(UUID().uuidString).o")
        let temporaryDigest = parent.appendingPathComponent("tmp-\(UUID().uuidString).sha256")
        do {
            guard let digest = Self.digest(of: object) else {
                throw CacheError.io("cannot read \(object.path)")
            }
            // Most objects go into an existing fan-out directory. Avoid a
            // createDirectory call per object; create it only on ENOENT.
            if !FileManager.default.createFile(atPath: temporaryDigest.path, contents: Data(digest.utf8)) {
                try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
                guard FileManager.default.createFile(atPath: temporaryDigest.path, contents: Data(digest.utf8))
                else { throw CacheError.io("cannot write \(temporaryDigest.path)") }
            }
            guard rename(temporaryDigest.path, digestPath(forKey: key).path) == 0 else {
                throw CacheError.io(String(cString: strerror(errno)))
            }
            // A copy, not a link: the build may still change its own file.
            try copy(object, to: temporary, linking: false)
            chmod(temporary.path, 0o444)
            // Replaces an entry that another build just stored.
            guard rename(temporary.path, target.path) == 0 else {
                throw CacheError.io(String(cString: strerror(errno)))
            }
        } catch {
            unlink(temporary.path)
            unlink(temporaryDigest.path)
            throw CacheError.io("cannot store \(key): \(error)")
        }
    }

    /// Put a cached object at `dst` (overwriting a stale temp file). Throws
    /// `CacheError.damaged`, and removes the entry, if the object is not
    /// the one that was stored.
    public func fetch(key: String, to dst: URL) throws {
        guard let src = lookup(key: key) else {
            throw CacheError.io("cache miss for \(key)")
        }
        do {
            unlink(dst.path)
            try copy(src, to: dst, linking: true)
        } catch {
            throw CacheError.io("cannot fetch \(key): \(error)")
        }
        // What the build reads is checked, after it was taken.
        let stored = try? String(contentsOf: digestPath(forKey: key), encoding: .utf8)
        guard let stored, Self.digest(of: dst) == stored else {
            unlink(dst.path)
            unlink(src.path)
            unlink(digestPath(forKey: key).path)
            throw CacheError.damaged(src.path)
        }
        // `prune` removes what was not used for the longest time.
        utimes(src.path, nil)
    }

    /// A copy-on-write clone where the file system has them, else a hard
    /// link if `linking`, else a copy.
    private func copy(_ source: URL, to target: URL, linking: Bool) throws {
        #if canImport(Darwin)
        if clonefile(source.path, target.path, 0) == 0 { return }
        #endif
        if !linking || link(source.path, target.path) != 0 {
            try FileManager.default.copyItem(at: source, to: target)
        }
    }

    /// The SHA-256 of a file's bytes.
    static func digest(of file: URL) -> String? {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        var digest = SHA256.Digest()
        data.withUnsafeBytes { digest.update($0) }
        return digest.finalize()
    }

    /// Remove the entries that were not used for the longest time if the
    /// cache is larger than `limit` bytes, and what builds recorded about
    /// outputs a month ago. Entries of the last hour stay, because a build
    /// may be using them.
    public func prune(limit: Int = 5 << 30, now: Date = Date()) {
        // Nothing is removed from a directory that is not only a cache.
        guard CacheMarker.isMarked(dir.path) else { return }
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
        // An object's digest goes with it.
        let entries = files(in: "objects").filter { $0.url.pathExtension != "sha256" } + files(in: "module-index")
        var size = entries.reduce(0) { $0 + $1.size }
        guard size > limit else { return }
        // Some room, so that the next build does not have to do this again.
        for entry in entries.sorted(by: { $0.used < $1.used }) {
            if size <= limit / 5 * 4 || now.timeIntervalSince(entry.used) < 3600 { break }
            try? FileManager.default.removeItem(at: entry.url)
            if entry.url.pathExtension == "o" {
                unlink(entry.url.deletingPathExtension().appendingPathExtension("sha256").path)
            }
            size -= entry.size
        }
    }
}

/// Length-prefixed key over the ordered parts: no ambiguity from
/// concatenation, no dependence on part contents.
public func cacheKey(parts: [String]) -> String {
    var digest = SHA256.Digest()
    for part in parts {
        digest.update("\(part.utf8.count):")
        digest.update(part)
        digest.update("\n")
    }
    return digest.finalize()
}

public enum CacheError: Error, Sendable, CustomStringConvertible {
    case io(String)
    /// The object at this path was not the one stored, and is removed.
    case damaged(String)

    public var description: String {
        switch self {
        case .io(let message): return message
        case .damaged(let path): return "the cached object \(path) differs from what was stored"
        }
    }
}
