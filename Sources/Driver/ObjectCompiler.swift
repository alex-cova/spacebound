import Cache
import Foundation
import BuildSupport

/// Clang invocations with an optional content-addressed object cache.
/// Keys embed every input affecting the object, so hits are always valid;
/// cache I/O problems degrade to recompiling (plus one stderr warning)
/// rather than failing the build.
struct ObjectCompiler: Sendable {
    /// What the source file holds, which decides the optimization flags.
    enum Language: Sendable {
        case ir
        case c
        /// The C runtime. Every profile optimizes it: at `-O0` the collector
        /// and every runtime function run about 3 times slower, and its
        /// object is compiled once for each runtime in a cache.
        case runtime
    }

    let clang: String
    let targetTriple: String
    let optimization: OptimizationLevel
    let keyPrefix: [String]
    let cache: ObjectCache?
    /// Codegen profile of LLVM modules. C runtime objects do not depend on it,
    /// so their cache keys stay shared between profiles when the flags match.
    let codegenProfile: CompilationProfile
    /// SDK flags for iOS device/simulator targets.
    let sdkFlags: [String]

    init(
        clang: String, targetTriple: String, optimization: OptimizationLevel,
        keyPrefix: [String], cache: ObjectCache?,
        codegenProfile: CompilationProfile = .standard
    ) {
        self.clang = clang
        self.targetTriple = targetTriple
        self.optimization = optimization
        self.keyPrefix = keyPrefix
        self.cache = cache
        self.codegenProfile = codegenProfile
        self.sdkFlags = targetSDKFlags(targetTriple)
    }

    func optimizationFlags(for language: Language) -> [String] {
        switch language {
        case .ir: optimization.irFlags
        case .c: optimization.cFlags
        case .runtime: OptimizationLevel.speed.cFlags
        }
    }

    /// Everything above the object's own key. The profile is part of LLVM
    /// module identity because it changes generated code (stack vs heap
    /// objects); the C runtime and launcher are keyed by their exact inputs.
    func identity(for language: Language) -> [String] {
        var parts = keyPrefix
        if language == .ir { parts += ["profile", codegenProfile.rawValue] }
        parts.append(optimizationFlags(for: language).joined(separator: " "))
        return parts
    }

    /// Cache key for one object. The optimization flags are part of it, so
    /// levels never share objects.
    func digest(language: Language, key: [String]) -> String {
        cacheKey(parts: identity(for: language) + key)
    }

    /// The key of the object of an LLVM module.
    func moduleDigest(_ module: [UInt8]) -> String {
        cacheKey(parts: identity(for: .ir) + ["class"], last: module)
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
        do {
            try cache.fetch(key: digest, to: output)
            return true
        } catch CacheError.damaged(let path) {
            writeStandardError("spacebound: warning: removed \(path), which differs from the object stored there; compiling it again\n")
            return false
        } catch {
            return false
        }
    }

    /// The cached object itself, without materializing a hard link or copy in
    /// a temporary directory. The linker can read the cache file directly
    /// after its stored digest has been verified.
    func cachedObjectURL(digest: String) -> URL? {
        guard let cache, let url = cache.verifiedObject(key: digest) else { return nil }
        cache.touch(url)
        return url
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
        if language == .ir {
            try fillLineTable(of: output, args: optimizationFlags(for: language) + args)
        }
        store(digest: digest, output: output)
    }

    /// See `LineTableFiller`. Codegen left room for as many lines as calls
    /// usually have. Where Clang moved the code around so much that they need
    /// more, compile the module once more with that.
    private func fillLineTable(of object: URL, args: @autoclosure () -> [String]) throws {
        do {
            try LineTableFiller.fill(object)
        } catch let error as LineTableFiller.NoRoom {
            let args = args()
            guard let input = args.firstIndex(of: "ir").map({ URL(fileURLWithPath: args[$0 + 1]) }) else { throw error }
            let module = try String(contentsOf: input, encoding: .utf8)
            guard let room = module.range(of: #"(?<=\n@sb_line_rows = internal constant \[)\d+"#, options: .regularExpression)
            else { throw error }
            try Data(module.replacingCharacters(in: room, with: "\(error.needed)").utf8).write(to: input)
            try runClang(clang, args: args)
            try LineTableFiller.fill(object)
        }
    }

    private func store(digest: String, output: URL) {
        guard let cache else { return }
        do {
            try cache.store(object: output, key: digest)
        } catch {
            writeStandardError("spacebound: warning: cache store failed: \(error)\n")
        }
    }

    struct BatchResult: Sendable {
        var processInvocations = 0
        var compileSeconds = 0.0
        var lineTableSeconds = 0.0
        var storeSeconds = 0.0
    }

    struct RawIRBatch: Sendable {
        var processInvocations = 0
        var compileSeconds = 0.0
        /// False when the batch failed and each module was compiled (and
        /// finalized) individually as a fallback.
        var needsFinalize = true
    }

    struct FinalizeResult: Sendable {
        var lineTableSeconds = 0.0
        var storeSeconds = 0.0
    }

    /// Compile several LLVM modules with one Clang process. Clang writes each
    /// object beside its input when no `-o` is given, so `workingDirectory`
    /// must be the directory that holds the `.ll` files. If the batch fails,
    /// compile its files one by one so the error names the class.
    func compileIRBatchRaw(_ jobs: [IRJob], workingDirectory: URL) throws -> RawIRBatch {
        guard !jobs.isEmpty else { return RawIRBatch() }
        let inputs = jobs.map(\.input.path)
        let args = optimizationFlags(for: .ir)
            + ["-c", "-x", "ir"] + inputs + ["--target=\(targetTriple)"] + sdkFlags
        let compileStarted = Date()
        do {
            try runClang(clang, args: args, directory: workingDirectory)
            return RawIRBatch(
                processInvocations: 1,
                compileSeconds: Date().timeIntervalSince(compileStarted),
                needsFinalize: true)
        } catch {
            for job in jobs {
                try build(
                    language: .ir, digest: job.digest,
                    args: [
                        "-c", "-x", "ir", job.input.path, "-o", job.output.path,
                        "--target=\(targetTriple)",
                    ] + sdkFlags,
                    output: job.output)
            }
            return RawIRBatch(
                processInvocations: 1 + jobs.count,
                compileSeconds: Date().timeIntervalSince(compileStarted),
                needsFinalize: false)
        }
    }

    /// Fill the line table section and publish each object after a raw batch
    /// compile. Kept separate so backend workers can overlap this I/O with
    /// another Clang process.
    func finalizeIRBatch(_ jobs: [IRJob]) throws -> FinalizeResult {
        var result = FinalizeResult()
        for job in jobs {
            let lineStarted = Date()
            try fillLineTable(
                of: job.output,
                args: optimizationFlags(for: .ir) + [
                    "-c", "-x", "ir", job.input.path, "-o", job.output.path, "--target=\(targetTriple)",
                ] + sdkFlags)
            result.lineTableSeconds += Date().timeIntervalSince(lineStarted)
            let storeStarted = Date()
            store(digest: job.digest, output: job.output)
            result.storeSeconds += Date().timeIntervalSince(storeStarted)
        }
        return result
    }

    @discardableResult
    func compileIRBatch(_ jobs: [IRJob], workingDirectory: URL) throws -> BatchResult {
        let raw = try compileIRBatchRaw(jobs, workingDirectory: workingDirectory)
        var result = BatchResult(
            processInvocations: raw.processInvocations, compileSeconds: raw.compileSeconds)
        if raw.needsFinalize {
            let finalized = try finalizeIRBatch(jobs)
            result.lineTableSeconds = finalized.lineTableSeconds
            result.storeSeconds = finalized.storeSeconds
        }
        return result
    }
}
