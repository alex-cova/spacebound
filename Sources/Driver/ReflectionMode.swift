import BuildSupport
/// Reflection compilation mode for `spacebound build`.
public enum ReflectionMode: String, Sendable, Codable {
    /// Closed-world default: reflection metadata is emitted, but only
    /// ordinarily reachable bodies are compiled; unreached members stay
    /// omitted and trap loudly if reflectively invoked.
    case minimal
    /// For a program on top of a framework: every member of the input that
    /// holds the main class, and elsewhere the constructors of the classes
    /// that reached code names with a class literal, as a framework does for
    /// the classes it makes by reflection.
    case app
    /// Infer reflection roots from framework rules, metadata and bytecode
    /// instead of rooting all application methods. Unresolved sites either
    /// retain a conservative bounded fallback or fail in strict mode.
    case inferred
    /// Include every code-carrying method of every included (non-admitted,
    /// non-library) class so reflective discovery finds compiled bodies.
    /// Members that fail analysis stay omitted (reported in stats as
    /// `reflect_omitted`) instead of failing the build. Classes are never
    /// initialized merely for being included.
    case full
}
