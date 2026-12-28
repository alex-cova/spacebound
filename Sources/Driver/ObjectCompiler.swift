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
        if fetch(digest: digest, output: output) { return true }
        try build(language: language, digest: digest, args: args, output: output)
        return false
    }

    /// Get an object from the cache, if it is there.
    func fetch(digest: String, output: URL) -> Bool {
        // A failure is a lost race or an unreadable entry: compile instead.
        guard let cache, cache.lookup(key: digest) != nil else { return false }
        return (try? cache.fetch(key: digest, to: output)) != nil
    }

    /// One LLVM module of a batch, with the cache key of its object.
    struct IRJob: Sendable {
        let digest: String
        let input: URL
        let output: URL
    }

    /// Run Clang, and keep the object in the cache.
    func build(language: Language, digest: String, args: [String], output: URL) throws {
        try runClang(clang, args: optimizationFlags(for: language) + args)
        store(digest: digest, output: output)
    }

    private func store(digest: String, output: URL) {
        guard let cache else { return }
        do {
            try cache.store(object: output, key: digest)
        } catch {
            writeStandardError("spacebound: warning: cache store failed: \(error)\n")
        }
    }

    /// Compile several LLVM modules with one Clang process. Clang writes each
    /// object beside its input when no `-o` is given, so `workingDirectory`
    /// must be the directory that holds the `.ll` files. If the batch fails,
    /// compile its files one by one so the error names the class.
    func compileIRBatch(_ jobs: [IRJob], workingDirectory: URL) throws {
        guard !jobs.isEmpty else { return }
        let inputs = jobs.map(\.input.path)
        let args = optimizationFlags(for: .ir)
            + ["-c", "-x", "ir"] + inputs + ["--target=\(targetTriple)"]
        do {
            try runClang(clang, args: args, directory: workingDirectory)
        } catch {
            for job in jobs {
                try build(
                    language: .ir, digest: job.digest,
                    args: [
                        "-c", "-x", "ir", job.input.path, "-o", job.output.path,
                        "--target=\(targetTriple)",
                    ],
                    output: job.output)
            }
            return
        }
        for job in jobs {
            store(digest: job.digest, output: job.output)
        }
    }
}
