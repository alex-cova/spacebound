import Foundation

/// A located Clang binary.
public struct ResolvedClang: Sendable {
    /// Absolute path of the Clang binary to invoke.
    public let path: String
    /// True when the path came from `--clang` rather than PATH lookup.
    public let fromExplicitFlag: Bool
}

public enum ClangError: Error, CustomStringConvertible, Sendable {
    case notFoundOnPath
    case notExecutable(String)
    case commandFailed(String, Int32)

    public var description: String {
        switch self {
        case .notFoundOnPath:
            return "no `clang` found on PATH (pass --clang <path>)"
        case .notExecutable(let path):
            return "`\(path)` is not an executable file"
        case .commandFailed(let command, let status):
            return "`\(command)` exited with status \(status)"
        }
    }
}

public enum Clang {
    /// Clang selection: `--clang <path>` when given, otherwise the first
    /// `clang` on PATH. The Swift toolchain ships its own Clang, so the
    /// resolved path is recorded in every report and cache key.
    public static func resolve(explicitPath: String?) throws -> ResolvedClang {
        if let explicitPath {
            guard FileManager.default.isExecutableFile(atPath: explicitPath) else {
                throw ClangError.notExecutable(explicitPath)
            }
            return ResolvedClang(path: explicitPath, fromExplicitFlag: true)
        }
        guard let found = findOnPath("clang") else {
            throw ClangError.notFoundOnPath
        }
        return ResolvedClang(path: found, fromExplicitFlag: false)
    }
}

/// The Apple SDK flag a target needs (iOS device or simulator). macOS uses
/// the host SDK that the system Clang driver selects itself.
func targetSDKFlags(_ target: String) -> [String] {
    guard target.contains("-apple-ios") else { return [] }
    let sdk = target.contains("-simulator") ? "iphonesimulator" : "iphoneos"
    guard let path = try? captureOutput("/usr/bin/xcrun", ["--sdk", sdk, "--show-sdk-path"])
        .trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty
    else { return [] }
    return ["-isysroot", path]
}

/// First executable named `name` on PATH, or nil.
func findOnPath(_ name: String) -> String? {
    let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
    for dir in pathEnv.split(separator: ":") {
        let candidate = (dir as NSString).appendingPathComponent(name)
        if FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
    }
    return nil
}

/// Run `path` with `args`, capturing merged stdout+stderr.
/// Throws on launch failure or nonzero exit.
func captureOutput(_ path: String, _ args: [String]) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = args
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    process.waitUntilExit()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    guard process.terminationStatus == 0 else {
        throw ClangError.commandFailed("\(path) \(args.joined(separator: " "))", process.terminationStatus)
    }
    return String(data: data, encoding: .utf8) ?? ""
}
