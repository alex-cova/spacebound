import BuildSupport
/// Compilation profile: which optional whole-program passes run and which
/// optimization level is the default when `-O` is not given explicitly.
///
/// The default profile preserves the compiler's established behavior. The
/// development profile skips the interprocedural stack-allocation pass so
/// objects are heap allocated through the existing runtime; Java semantics,
/// verification, reflection, GC, safepoints and line traces are unchanged.
/// The release profile is the optimized deployment profile.
public enum CompilationProfile: String, Sendable, Codable, CaseIterable {
    /// Existing behavior, with optimization chosen by `-O` (default `-O0`).
    case standard = "default"
    /// Iterative development: cheap codegen without optional whole-program passes.
    case development = "dev"
    /// Optimized native executable for deployment.
    case release = "release"

    /// Optimization level used when the command line has no explicit `-O`.
    public var defaultOptimization: OptimizationLevel {
        switch self {
        case .standard, .development: return .none
        case .release: return .speed
        }
    }

    /// Whether to run the interprocedural object-use/stack-allocation pass.
    /// Without it every object is allocated on the heap by the existing runtime.
    public var runsStackAllocationAnalysis: Bool {
        switch self {
        case .standard, .release: return true
        case .development: return false
        }
    }
}

/// Clang optimization level for generated modules, the runtime, and the
/// launcher. Raw values are the CLI spellings (`-O0`, `-O2`).
public enum OptimizationLevel: String, Sendable, Codable, CaseIterable {
    /// Default: no optimization.
    case none = "0"
    /// `clang -O2`.
    case speed = "2"

    /// Flags for a textual LLVM IR module. The IR carries no TBAA metadata,
    /// `nsw`, or fast-math flags, so the level alone is enough for the code.
    /// The sections are for the linker, as below.
    var irFlags: [String] { ["-O\(rawValue)", "-ffunction-sections"] }

    /// Flags for the C runtime and launcher. Above `-O0`, Clang acts on
    /// assumptions the runtime does not meet or that change JVM results:
    /// - `-fno-strict-aliasing`: heap objects are written through one struct
    ///   type and read through another (every struct repeats the `cls` header).
    /// - `-fwrapv`: Java integer arithmetic wraps.
    /// - `-ffp-contract=off`: fusing `a * b + c` skips a rounding step the
    ///   JVM performs, and arm64 always has the instruction.
    ///
    /// A section for each function and each variable lets the linker leave out
    /// what a program doesn't use. See `unusedCodeFlags`.
    var cFlags: [String] {
        // Stack traces follow the frame pointers, through the functions of the
        // runtime as well. No native exception or unwinder walks these frames,
        // so omit the unwind tables that would otherwise fill the image.
        let sections = ["-ffunction-sections", "-fdata-sections"]
        let noUnwind = ["-fno-omit-frame-pointer", "-fno-unwind-tables", "-fno-asynchronous-unwind-tables"]
        return switch self {
        case .none: ["-O0"] + sections + noUnwind
        case .speed: ["-O2", "-fno-strict-aliasing", "-fwrapv", "-ffp-contract=off"] + sections + noUnwind
        }
    }
}

/// Linker flags for an executable. `-dead_strip` leaves out functions and
/// variables that nothing refers to; a small program uses about a quarter of
/// the runtime. A native image has no plugins or runtime symbol lookups, so
/// Mach-O exports no symbols (`-no_exported_symbols`) and keeps no local
/// symbol table (`-x`): the 900k entry/reflection labels of a large image are
/// not needed by the kernel, dyld or the program. See `docs/binary-size.md`.
func unusedCodeFlags(targetTriple: String) -> [String] {
    if targetTriple.contains("apple") {
        return ["-Wl,-dead_strip", "-Wl,-no_exported_symbols", "-Wl,-x"]
    }
    return ["-Wl,--gc-sections", "-Wl,-s", "-lm"]
}
