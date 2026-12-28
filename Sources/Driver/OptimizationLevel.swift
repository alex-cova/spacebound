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
