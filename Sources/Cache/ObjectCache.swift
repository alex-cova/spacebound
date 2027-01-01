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
        // Said to be a file, or `URL` asks the file system.
        URL(fileURLWithPath: stem(forKey: key) + ".o", isDirectory: false)
    }

    /// Where the digest of the object of `key` is.
    func digestPath(forKey key: String) -> URL {
        URL(fileURLWithPath: stem(forKey: key) + ".sha256", isDirectory: false)
    }

    private func stem(forKey key: String) -> String {
        "\(objects)/\(key.prefix(2))/\(key.dropFirst(2))"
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
            if let attributes = try? FileManager.default.attributesOfItem(atPath: target.path),
                let size = attributes[.size] as? NSNumber
            {
                adjustUsage(by: size.int64Value)
            }
        } catch {
            unlink(temporary.path)
            unlink(temporaryDigest.path)
            throw CacheError.io("cannot store \(key): \(error)")
        }
    }

    /// Record that a cached object was used, for prune's LRU.
    public func touch(_ url: URL) {
        utimes(url.path, nil)
    }

    /// Check that the cached object still matches its stored digest, removing
    /// a damaged entry and returning the verified read-only path. The linker
    /// can read this path directly instead of cloning it into a temp file.
    ///
    /// A build does this for every object that it reuses, so it goes by paths
    /// and makes no `URL` or `Data` until the entry has passed.
    public func verifiedObject(key: String) -> URL? {
        let stem = stem(forKey: key)
        let object = stem + ".o"
        let digestFile = stem + ".sha256"
        var info = stat()
        guard stat(object, &info) == 0, info.st_size > 0 else { return nil }
        let file = open(digestFile, O_RDONLY | O_CLOEXEC)
        guard file >= 0 else { return nil }
        // One byte more than a digest, so that a longer file does not pass.
        let stored = withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 65) { buffer in
            var count = 0
            while count < buffer.count {
                let taken = read(file, buffer.baseAddress! + count, buffer.count - count)
                if taken < 0, errno == EINTR { continue }
                if taken <= 0 { break }
                count += taken
            }
            return String(decoding: buffer[..<count], as: UTF8.self)
        }
        close(file)
        guard SHA256.hex(fileAt: object)?.digest == stored else {
            unlink(object)
            unlink(digestFile)
            return nil
        }
        return URL(fileURLWithPath: object, isDirectory: false)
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
        SHA256.hex(fileAt: file.path)?.digest
    }

    /// About how many bytes `prune` counts. The name changes with what that
    /// is, so that a marker of less is not taken for one of it all.
    private func usagePath() -> String { objects + "/.usage-all" }

    private func readUsage() -> Int64? {
        let fd = open(usagePath(), O_RDONLY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var buffer = [UInt8](repeating: 0, count: 64)
        let count = read(fd, &buffer, buffer.count)
        guard count > 0 else { return nil }
        let text = String(decoding: buffer[0 ..< count], as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Int64(text)
    }

    /// Count bytes that something else wrote into the directory.
    public func adjustUsage(by delta: Int64) {
        let fd = open(usagePath(), O_RDWR)
        guard fd >= 0 else { return }
        defer { close(fd) }
        _ = flock(fd, LOCK_EX)
        defer { _ = flock(fd, LOCK_UN) }
        var buffer = [UInt8](repeating: 0, count: 64)
        let count = read(fd, &buffer, buffer.count)
        let text = count > 0
            ? String(decoding: buffer[0 ..< count], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            : "0"
        let value = max(0, (Int64(text) ?? 0) + delta)
        let bytes = Array("\(value)\n".utf8)
        _ = lseek(fd, 0, SEEK_SET)
        _ = ftruncate(fd, 0)
        _ = bytes.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
    }

    private func writeUsage(_ value: Int64) {
        let path = usagePath()
        let temp = path + "-tmp-\(ProcessInfo.processInfo.processIdentifier)"
        let data = Data("\(value)\n".utf8)
        guard FileManager.default.createFile(atPath: temp, contents: data) else { return }
        if rename(temp, path) != 0 { unlink(temp) }
    }

    /// Remove the entries that were not used for the longest time if the
    /// cache is larger than `limit` bytes, and what builds recorded about
    /// outputs a month ago. Entries of the last hour stay, because a build
    /// may be using them.
    public func prune(limit: Int = 5 << 30, now: Date = Date()) {
        // Nothing is removed from a directory that is not only a cache.
        guard CacheMarker.isMarked(dir.path) else { return }
        // Fast path: an up-to-date usage marker under the limit avoids
        // enumerating the whole cache on every build with many cache misses.
        if let used = readUsage(), used <= Int64(limit) { return }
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
        // An object's digest goes with it, and a summary of reachability with
        // the files of the same name that add to it.
        typealias Entry = (urls: [URL], size: Int, used: Date)
        let objectEntries: [Entry] = files(in: "objects").filter {
            $0.url.pathExtension != "sha256" && !$0.url.lastPathComponent.hasPrefix(".usage")
        }.map { file in
            let digest = file.url.pathExtension == "o"
                ? [file.url.deletingPathExtension().appendingPathExtension("sha256")] : []
            return ([file.url] + digest, file.size, file.used)
        }
        var summaries: [String: Entry] = [:]
        for file in files(in: "reachability") {
            let name = file.url.lastPathComponent.prefix { $0 != "." }
            let key = file.url.deletingLastPathComponent().path + "/" + name
            var entry = summaries[key] ?? ([], 0, .distantPast)
            entry.urls.append(file.url)
            entry.size += file.size
            entry.used = max(entry.used, file.used)
            summaries[key] = entry
        }
        let entries = objectEntries + summaries.values
            + (files(in: "module-index") + files(in: "layout")).map { ([$0.url], $0.size, $0.used) }
        var size = entries.reduce(0) { $0 + $1.size }
        guard size > limit else {
            writeUsage(Int64(size))
            return
        }
        // Some room, so that the next build does not have to do this again.
        for entry in entries.sorted(by: { $0.used < $1.used }) {
            if size <= limit / 5 * 4 || now.timeIntervalSince(entry.used) < 3600 { break }
            for url in entry.urls { unlink(url.path) }
            size -= entry.size
        }
        writeUsage(Int64(size))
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

/// `cacheKey(parts:)` of the parts and one more that is bytes.
public func cacheKey(parts: [String], last: [UInt8]) -> String {
    var digest = SHA256.Digest()
    updateCacheKey(&digest, parts: parts)
    digest.update("\(last.count):")
    digest.update(last)
    digest.update("\n")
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
