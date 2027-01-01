import Cache
import Foundation
import BuildSupport

/// Objects of LLVM modules, which the linked LLVM makes, and of C sources,
/// which Clang makes, with an optional content-addressed object cache.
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
    /// What LLVM compiles modules for.
    let irTarget: IRTarget

    init(
        clang: String, targetTriple: String, optimization: OptimizationLevel,
        keyPrefix: [String], cache: ObjectCache?,
        codegenProfile: CompilationProfile = .standard
    ) throws {
        self.clang = clang
        self.targetTriple = targetTriple
        self.optimization = optimization
        self.keyPrefix = keyPrefix
        self.cache = cache
        self.codegenProfile = codegenProfile
        self.irTarget = try IRTarget(
            triple: effectiveTriple(clang: clang, target: targetTriple, cacheDir: cache?.dir.path),
            optimization: optimization)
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
        if language == .ir {
            parts += ["profile", codegenProfile.rawValue] + irTarget.identity
        }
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
        guard let cache else { return nil }
        guard let trace = BuildTrace.shared else {
            guard let url = cache.verifiedObject(key: digest) else { return nil }
            cache.touch(url)
            return url
        }
        guard let url = trace.time("object_verify", { cache.verifiedObject(key: digest) }) else { return nil }
        trace.time("object_touch") { cache.touch(url) }
        var info = stat()
        if stat(url.path, &info) == 0 { trace.add("object_verify.bytes", Double(info.st_size)) }
        return url
    }

    /// One LLVM module, with the cache key of its object.
    struct IRJob: Sendable {
        let digest: String
        /// The class, for messages.
        let name: String
        let ir: [UInt8]
        let output: URL
    }

    /// Run Clang, and keep the object in the cache.
    func build(language: Language, digest: String, args: [String], output: URL) throws {
        try runClang(clang, args: optimizationFlags(for: language) + args)
        store(digest: digest, output: output)
    }

    func store(digest: String, output: URL) {
        guard let cache else { return }
        do {
            try cache.store(object: output, key: digest)
        } catch {
            writeStandardError("spacebound: warning: cache store failed: \(error)\n")
        }
    }

    /// What compiling one module took.
    struct IRResult: Sendable {
        var compileSeconds = 0.0
        var parseSeconds = 0.0
        var optimizeSeconds = 0.0
        var emitSeconds = 0.0
        var lineTableSeconds = 0.0
        var storeSeconds = 0.0
    }

    /// Compile one LLVM module, fill its line table and keep the object in
    /// the cache. `llvm` is the calling worker's own, made on its first use.
    func compileIR(_ job: IRJob, llvm: inout LLVMCompiler?) throws -> IRResult {
        var result = IRResult()
        func object(_ ir: [UInt8]) throws -> [UInt8] {
            let started = Date()
            defer { result.compileSeconds += Date().timeIntervalSince(started) }
            let compiler = try llvm ?? LLVMCompiler(irTarget)
            llvm = compiler
            let compiled = try compiler.compile(ir, name: job.name)
            result.parseSeconds += compiled.parseSeconds
            result.optimizeSeconds += compiled.optimizeSeconds
            result.emitSeconds += compiled.emitSeconds
            return compiled.bytes
        }
        var bytes = try object(job.ir)
        var lineStarted = Date()
        do {
            try LineTableFiller.fill(&bytes, name: job.name)
        } catch let error as LineTableFiller.NoRoom {
            // Codegen left room for as many lines as calls usually have. Where
            // LLVM moved the code around so much that they need more, compile
            // the module once more with that.
            var module = String(decoding: job.ir, as: UTF8.self)
            guard let room = module.range(
                of: #"(?<=\n@sb_line_rows = internal constant \[)\d+"#, options: .regularExpression)
            else { throw error }
            module.replaceSubrange(room, with: "\(error.needed)")
            bytes = try object(Array(module.utf8))
            lineStarted = Date()
            try LineTableFiller.fill(&bytes, name: job.name)
        }
        result.lineTableSeconds = Date().timeIntervalSince(lineStarted)
        let storeStarted = Date()
        do {
            try Data(bytes).write(to: job.output)
        } catch {
            throw BuildError.io("cannot write \(job.output.path): \(error)")
        }
        store(digest: job.digest, output: job.output)
        result.storeSeconds = Date().timeIntervalSince(storeStarted)
        return result
    }
}
