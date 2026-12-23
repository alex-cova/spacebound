/// Reflection compilation mode for `spacebound build`.
public enum ReflectionMode: String, Sendable, Codable {
    /// Closed-world default: reflection metadata is emitted, but only
    /// ordinarily reachable bodies are compiled; unreached members stay
    /// omitted and trap loudly if reflectively invoked.
    case minimal
    /// Include every code-carrying method of every included (non-admitted,
    /// non-library) class so reflective discovery finds compiled bodies.
    /// Members that fail analysis stay omitted (reported in stats as
    /// `reflect_omitted`) instead of failing the build. Classes are never
    /// initialized merely for being included.
    case full
}
