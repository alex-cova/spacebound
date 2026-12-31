import BuildSupport
import Cache
import CLLVMBridge
import Foundation

/// What decides the objects that LLVM makes of a module, besides the module.
struct IRTarget: Sendable {
    /// The triple that Clang would compile the module for.
    let triple: String
    let optimization: OptimizationLevel

    /// Part of the cache key of every object that LLVM makes.
    var identity: [String] {
        [
            "llvm", String(cString: sb_llvm_version()), String(sb_llvm_revision()),
            triple, String(cString: sb_llvm_cpu(triple)),
        ]
    }
}

/// The version of the LLVM that compiles Java modules.
let llvmVersion = String(cString: sb_llvm_version())

/// One LLVM compiler of the bridge. Not Sendable: each worker makes its own.
final class LLVMCompiler {
    struct Object {
        var bytes: [UInt8]
        var parseSeconds: Double
        var optimizeSeconds: Double
        var emitSeconds: Double
    }

    private let compiler: OpaquePointer

    init(_ target: IRTarget) throws {
        #if DEBUG
        let verify = true
        #else
        let verify = ProcessInfo.processInfo.environment["SPACEBOUND_VERIFY_IR"] != nil
        #endif
        var error: UnsafeMutablePointer<CChar>?
        let created = target.triple.withCString { triple in
            var options = sb_llvm_options(
                triple: triple, optimization: target.optimization == .none ? 0 : 2, verify: verify ? 1 : 0)
            return sb_llvm_create(&options, &error)
        }
        guard let created else { throw BuildError.llvmFailed(Self.take(error)) }
        compiler = created
    }

    deinit { sb_llvm_destroy(compiler) }

    /// The object of a module of textual IR. `name` names it in messages.
    func compile(_ ir: [UInt8], name: String) throws -> Object {
        var buffer = sb_llvm_buffer()
        var times = sb_llvm_times()
        var error: UnsafeMutablePointer<CChar>?
        let status = ir.withUnsafeBytes { bytes in
            sb_llvm_compile(
                compiler, bytes.bindMemory(to: CChar.self).baseAddress, bytes.count, name, &buffer, &times, &error)
        }
        guard status == 0 else { throw BuildError.llvmFailed(Self.take(error)) }
        defer { sb_llvm_buffer_free(&buffer) }
        let bytes = [UInt8](UnsafeRawBufferPointer(start: buffer.data, count: buffer.size))
        return Object(
            bytes: bytes, parseSeconds: times.parse, optimizeSeconds: times.optimize, emitSeconds: times.emit)
    }

    private static func take(_ message: UnsafeMutablePointer<CChar>?) -> String {
        guard let message else { return "unknown error" }
        defer { sb_llvm_string_free(message) }
        return String(cString: message)
    }
}

/// The triple that Clang compiles for when it is asked for `target`: it turns
/// `arm64-apple-darwin25.0.0` into `arm64-apple-macosx26.0.0`, and takes the
/// oldest macOS from the environment. `target` if Clang doesn't say.
func effectiveTriple(clang: String, target: String, cacheDir: String?) -> String {
    let file = cacheDir.map { directory in
        let key = cacheKey(parts: [
            "triple-v1", clang, fileIdentity(clang) ?? "", currentClangVersion(ResolvedClang(path: clang, fromExplicitFlag: false)), target,
        ] + clangEnvironment)
        return URL(fileURLWithPath: directory, isDirectory: true)
            .appendingPathComponent("builds", isDirectory: true)
            .appendingPathComponent("triple-\(key)")
    }
    if let file, let cached = try? String(contentsOf: file, encoding: .utf8), !cached.isEmpty {
        return cached
    }
    guard
        let output = try? captureOutput(
            clang, ["-###", "-c", "-x", "ir", "/dev/null", "-o", "/dev/null", "--target=\(target)"]),
        let match = output.range(of: #"(?<="-triple" ")[^"]+"#, options: .regularExpression)
    else { return target }
    let triple = String(output[match])
    if let file {
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? triple.write(to: file, atomically: true, encoding: .utf8)
    }
    return triple
}
