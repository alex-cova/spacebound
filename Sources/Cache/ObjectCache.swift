import Foundation

/// Content-addressed store for compiled objects. Keys embed every input
/// that affects the object (module text or source, target triple, Clang
/// version, Spacebound version and runtime ABI), so a hit is always valid and
/// no index or eviction is needed: `spacebound clean` wipes the directory.
public struct ObjectCache: Sendable {
    public let dir: URL

    public init(dir: String) throws {
        let root = URL(fileURLWithPath: dir)
        do {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent("objects"),
                withIntermediateDirectories: true)
        } catch {
            throw CacheError.io("cannot create cache dir \(dir): \(error)")
        }
        self.dir = root
    }

    /// Two-level fan-out keeps directory listings small.
    public func path(forKey key: String) -> URL {
        dir.appendingPathComponent("objects")
            .appendingPathComponent(String(key.prefix(2)))
            .appendingPathComponent(String(key.dropFirst(2)) + ".o")
    }

    public func lookup(key: String) -> URL? {
        let url = path(forKey: key)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Atomically publish `object` under `key` (same content races safely:
    /// keys determine content, so last-writer-wins is exact).
    public func store(object: URL, key: String) throws {
        let dst = path(forKey: key)
        do {
            try FileManager.default.createDirectory(
                at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            let tmp = dst.deletingLastPathComponent()
                .appendingPathComponent("tmp-\(UUID().uuidString).o")
            try FileManager.default.copyItem(at: object, to: tmp)
            if FileManager.default.fileExists(atPath: dst.path) {
                try FileManager.default.removeItem(at: dst)
            }
            try FileManager.default.moveItem(at: tmp, to: dst)
        } catch {
            throw CacheError.io("cannot store \(key): \(error)")
        }
    }

    /// Copy a cached object to `dst` (overwriting a stale temp file).
    public func fetch(key: String, to dst: URL) throws {
        guard let src = lookup(key: key) else {
            throw CacheError.io("cache miss for \(key)")
        }
        do {
            if FileManager.default.fileExists(atPath: dst.path) {
                try FileManager.default.removeItem(at: dst)
            }
            try FileManager.default.copyItem(at: src, to: dst)
        } catch {
            throw CacheError.io("cannot fetch \(key): \(error)")
        }
    }
}

/// Length-prefixed key over the ordered parts: no ambiguity from
/// concatenation, no dependence on part contents.
public func cacheKey(parts: [String]) -> String {
    SHA256.hex(parts.map { "\($0.count):\($0)" }.joined(separator: "\n"))
}

public enum CacheError: Error, Sendable, CustomStringConvertible {
    case io(String)

    public var description: String {
        switch self {
        case .io(let message): return message
        }
    }
}
