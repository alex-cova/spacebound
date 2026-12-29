import BuildSupport
/// How much of a rejecting build to explore before reporting diagnostics.
public enum BuildInventoryMode: String, Sendable, Codable {
    /// Codegen every reachable module; aggregate all blockers (phase-6 default).
    case full
    /// Stop codegen after the first class that reports a blocker.
    case failFast = "fail-fast"
}
