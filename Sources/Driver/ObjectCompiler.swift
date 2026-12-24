import Cache
import Foundation

/// Clang invocations with an optional content-addressed object cache.
/// Keys embed every input affecting the object, so hits are always valid;
/// cache I/O problems degrade to recompiling (plus one stderr warning)
/// rather than failing the build.
struct ObjectCompiler: Sendable {
    /// What the source file holds, which decides the optimization flags.
    enum Language: Sendable {
        case ir
        case c
    }

    let clang: String
    let targetTriple: String
    let optimization: OptimizationLevel
    let keyPrefix: [String]
    let cache: ObjectCache?

    func optimizationFlags(for language: Language) -> [String] {
        switch language {
        case .ir: optimization.irFlags
        case .c: optimization.cFlags
        }
    }

    /// Cache key for one object. The optimization flags are part of it, so
    /// levels never share objects.
    func digest(language: Language, key: [String]) -> String {
        cacheKey(parts: keyPrefix + [optimizationFlags(for: language).joined(separator: " ")] + key)
    }

    /// Compile with `args` to `output`, reusing the cache when enabled.
    /// The optimization flags are added here. Returns whether the object
    /// came from the cache.
    func compile(language: Language, key: [String], args: [String], output: URL) throws -> Bool {
        let digest = digest(language: language, key: key)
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
        try runClang(clang, args: optimizationFlags(for: language) + args)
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
