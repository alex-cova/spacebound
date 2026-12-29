import Dispatch
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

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

private final class ProcessOutputBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func store(_ value: Data) {
        lock.withLock { data = value }
    }

    var value: Data {
        lock.withLock { data }
    }
}

/// Run `path` with `args`, capturing merged stdout+stderr.
/// The pipe is drained while the child runs, so a child that writes more than
/// the pipe buffer cannot deadlock before exit. An optional timeout kills a
/// child that does not finish in time. Throws on launch failure, timeout or
/// nonzero exit.
func captureOutput(
    _ path: String, _ args: [String], environment: [String: String]? = nil,
    timeout: TimeInterval? = nil
) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = args
    if let environment {
        process.environment = environment
    }
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    let command = "\(path) \(args.joined(separator: " "))"

    if let timeout {
        // Signal termination asynchronously and drain the pipe in parallel.
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        let box = ProcessOutputBox()
        let readDone = DispatchSemaphore(value: 0)
        do {
            try process.run()
        } catch {
            throw error
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            box.store(data)
            readDone.signal()
        }
        if exited.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            if exited.wait(timeout: .now() + 1) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = exited.wait(timeout: .now() + 2)
            }
            _ = readDone.wait(timeout: .now() + 2)
            throw ClangError.commandFailed("\(command) (timed out after \(timeout)s)", -1)
        }
        _ = readDone.wait(timeout: .now() + 2)
        guard process.terminationStatus == 0 else {
            throw ClangError.commandFailed(command, process.terminationStatus)
        }
        return String(data: box.value, encoding: .utf8) ?? ""
    }

    try process.run()
    // Read to EOF before waiting: the child blocks on write once the pipe
    // buffer (64 KiB on macOS) is full.
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw ClangError.commandFailed(command, process.terminationStatus)
    }
    return String(data: data, encoding: .utf8) ?? ""
}
