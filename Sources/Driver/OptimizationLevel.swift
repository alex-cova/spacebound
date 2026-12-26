/// Clang optimization level for generated modules, the runtime, and the
/// launcher. Raw values are the CLI spellings (`-O0`, `-O2`).
public enum OptimizationLevel: String, Sendable, Codable, CaseIterable {
    /// Default: no optimization.
    case none = "0"
    /// `clang -O2`.
    case speed = "2"

    /// Flags for a textual LLVM IR module. The IR carries no TBAA metadata,
    /// `nsw`, or fast-math flags, so the level alone is enough.
    var irFlags: [String] { ["-O\(rawValue)"] }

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
        let sections = ["-ffunction-sections", "-fdata-sections"]
        return switch self {
        case .none: ["-O0"] + sections
        case .speed: ["-O2", "-fno-strict-aliasing", "-fwrapv", "-ffp-contract=off"] + sections
        }
    }
}

/// The linker flag that leaves out functions and variables that nothing
/// refers to. A small program uses about a quarter of the runtime.
func unusedCodeFlags(targetTriple: String) -> [String] {
    [targetTriple.contains("apple") ? "-Wl,-dead_strip" : "-Wl,--gc-sections"]
}
