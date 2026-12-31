import Analysis
import ClassFile
import Foundation

public enum BuildError: Error, CustomStringConvertible, Sendable {
    case noInputs
    case noMainClass
    case noMainManifest
    case ambiguousMain([String])
    case noSuchClass(String)
    case noMainMethod(String)
    case diagnostics([UnsupportedDiagnostic])
    case unresolvedReflection([ReflectionUnresolvedSite])
    case clangFailed(command: String, output: String)
    case llvmFailed(String)
    case arFailed(command: String, output: String)
    case objcopyFailed(output: String)
    case io(String)
    /// Command-line usage error (exit status 2).
    case usage(String)
    /// The build received SIGINT or SIGTERM.
    case cancelled(Int32)

    public var description: String {
        switch self {
        case .noInputs:
            return "need at least one input JAR or directory"
        case .usage(let message):
            return message
        case .cancelled(let signal):
            return "interrupted by signal \(signal)"
        case .noMainClass:
            return "no class has a `public static void main(String[])` (use --main-class)"
        case .noMainManifest:
            return "no Main-Class in MANIFEST.MF (use --main-class)"
        case .ambiguousMain(let candidates):
            let names = candidates.sorted().joined(separator: ", ")
            return "multiple main classes found, use --main-class (\(names))"
        case .diagnostics(let diagnostics):
            return diagnostics.map(\.description).joined(separator: "\n")
        case .unresolvedReflection(let sites):
            return sites.map { site in
                "\(dotted(site.caller.className)).\(site.caller.name)\(site.caller.descriptor) at offset \(site.offset): "
                    + "unresolved reflection site (\(site.operation)): \(site.reason). "
                    + "Suggested hint: \(site.suggestedHint)"
            }.sorted().joined(separator: "\n")
        case .noSuchClass(let name):
            return "main class not found: \(dotted(name))"
        case .noMainMethod(let name):
            return "\(dotted(name)) has no `public static void main(String[])`"
        case .llvmFailed(let message):
            return "LLVM failed:\n\(message)"
        case .clangFailed(let command, let output):
            return output.isEmpty ? "clang failed: \(command)" : "clang failed:\n\(output)\n  command: \(command)"
        case .arFailed(let command, let output):
            return output.isEmpty ? "ar failed: \(command)" : "ar failed:\n\(output)\n  command: \(command)"
        case .objcopyFailed(let output):
            return "objcopy failed:\n\(output)"
        case .io(let message):
            return message
        }
    }
}

public func dotted(_ binary: String) -> String {
    binary.replacingOccurrences(of: "/", with: ".")
}
