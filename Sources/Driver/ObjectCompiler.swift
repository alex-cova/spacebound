import Cache
import Foundation

/// Clang invocations with an optional content-addressed object cache.
/// Keys embed every input affecting the object, so hits are always valid;
/// cache I/O problems degrade to recompiling (plus one stderr warning)
/// rather than failing the build.
struct ObjectCompiler: Sendable {
    let clang: String
    let targetTriple: String
    let keyPrefix: [String]
    let cache: ObjectCache?

    /// Compile with `args` to `output`, reusing the cache when enabled.
    /// Returns whether the object came from the cache.
    func compile(key: [String], args: [String], output: URL) throws -> Bool {
        let digest = cacheKey(parts: keyPrefix + key)
        if let cache {
            if cache.lookup(key: digest) != nil {
                do {
                    try cache.fetch(key: digest, to: output)
                    return true
                } catch {
                    // Lost race or unreadable entry: fall through and rebuild.
                }
            }
        }
        try runClang(clang, args: args)
        if let cache {
            do {
                try cache.store(object: output, key: digest)
            } catch {
                fputs("spacebound: warning: cache store failed: \(error)\n", stderr)
            }
        }
        return false
    }
}
