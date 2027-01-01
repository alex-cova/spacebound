import Cache
import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
import BuildSupport
#endif

/// The digest of the compiler's own executable, which is what tells one build
/// of it from another.
func compilerDigest(_ digests: DigestCache?) -> String? {
    Bundle.main.executablePath.flatMap { (digests ?? DigestCache(cacheDir: nil, key: [])).digest(of: $0) }
}

/// The digests of files that builds have read, so that a file that is as it
/// was is not read again. A file counts as unchanged if its size, inode and
/// times of modification and status change are. Tools can set the first time
/// back, but not the second.
final class DigestCache: @unchecked Sendable {
    private struct Stamp: Equatable {
        var size: Int64
        var modified: Int64
        var changed: Int64
        var inode: UInt64
        var device: Int64

        /// That of the file `path` leads to, or nil if there is none.
        init?(path: String) {
            var info = stat()
            guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            #if canImport(Darwin)
            let (modification, status) = (info.st_mtimespec, info.st_ctimespec)
            #else
            let (modification, status) = (info.st_mtim, info.st_ctim)
            #endif
            size = Int64(info.st_size)
            modified = Int64(modification.tv_sec) * 1_000_000_000 + Int64(modification.tv_nsec)
            changed = Int64(status.tv_sec) * 1_000_000_000 + Int64(status.tv_nsec)
            inode = UInt64(info.st_ino)
            device = Int64(info.st_dev)
        }

        init?(fields: [Substring]) {
            guard let size = Int64(fields[0]), let modified = Int64(fields[1]), let changed = Int64(fields[2]),
                let inode = UInt64(fields[3]), let device = Int64(fields[4])
            else { return nil }
            (self.size, self.modified, self.changed, self.inode, self.device) = (size, modified, changed, inode, device)
        }

        var fields: String { "\(size)\t\(modified)\t\(changed)\t\(inode)\t\(device)" }
    }

    private let file: URL?
    /// How long ago a file must have changed for its digest to be kept. A
    /// second write within the resolution of the file system's clock would
    /// leave the times as they were.
    private let settling: Double
    private let lock = NSLock()
    private var known: [String: (stamp: Stamp, digest: String)] = [:]
    /// What this build asked for. `save` keeps no more.
    private var asked: Set<String> = []
    private var modified = false
    /// Files that were read, for tests.
    private(set) var filesRead = 0

    /// `key` names what is built, so that each build has its own file.
    init(cacheDir: String?, key: [String], settling: Double = 2) {
        self.settling = settling
        file = cacheDir.map {
            URL(fileURLWithPath: $0, isDirectory: true)
                .appendingPathComponent("builds", isDirectory: true)
                .appendingPathComponent("digests-" + cacheKey(parts: key) + ".txt")
        }
        guard let file, let text = try? String(contentsOf: file, encoding: .utf8) else { return }
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: "\t", maxSplits: 6, omittingEmptySubsequences: false)
            guard fields.count == 7, let stamp = Stamp(fields: Array(fields[1 ..< 6])) else { continue }
            known[String(fields[6])] = (stamp, String(fields[0]))
        }
    }

    /// The SHA-256 of the bytes of a file, or nil if it cannot be read.
    func digest(of path: String) -> String? {
        let stamp = Stamp(path: path)
        let hit: String? = lock.withLock {
            asked.insert(path)
            guard let stamp, let known = known[path], known.stamp == stamp else { return nil }
            return known.digest
        }
        if let hit { return hit }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else { return nil }
        var hash = SHA256.Digest()
        data.withUnsafeBytes { hash.update($0) }
        let digest = hash.finalize()
        let now = Int64(Date().timeIntervalSince1970 * 1_000_000_000)
        lock.withLock {
            filesRead += 1
            modified = true
            // `stamp` is from before the read: a write during it shows next time.
            if let stamp, now - max(stamp.modified, stamp.changed) >= Int64(settling * 1_000_000_000),
                !path.contains("\n")
            {
                known[path] = (stamp, digest)
            } else {
                known[path] = nil
            }
        }
        return digest
    }

    /// Without the file, the next build only reads more.
    func save() {
        guard let file else { return }
        lock.withLock {
            guard modified || known.keys.contains(where: { !asked.contains($0) }) else { return }
            var lines = ""
            for (path, entry) in known where asked.contains(path) {
                lines += "\(entry.digest)\t\(entry.stamp.fields)\t\(path)\n"
            }
            try? FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(lines.utf8).write(to: file, options: .atomic)
            modified = false
        }
    }
}
