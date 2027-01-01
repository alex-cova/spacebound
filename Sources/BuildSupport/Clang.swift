import Dispatch
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif


/// The write end of the pipe that the signal handler reports to.
private nonisolated(unsafe) var interruptPipe: Int32 = -1

/// Tracks active child processes so an interrupted build can terminate them
/// and unwind through normal cleanup.
public final class BuildCancellation: @unchecked Sendable {
    public static let shared = BuildCancellation()

    private let lock = NSLock()
    private var installed = false
    private var source: DispatchSourceRead?
    private var signalNumber: Int32?
    private var processes: [ObjectIdentifier: Process] = [:]

    private init() {}

    public func install() {
        lock.lock()
        defer { lock.unlock() }
        guard !installed else { return }
        installed = true
        // A caught signal, not an ignored one with a Dispatch signal source:
        // Linux delivers nothing to the source of an ignored signal, and a
        // child would inherit it as ignored, while exec resets a caught one.
        var ends: [Int32] = [-1, -1]
        guard pipe(&ends) == 0 else { return }
        for end in ends { _ = fcntl(end, F_SETFD, FD_CLOEXEC) }
        let input = ends[0]
        interruptPipe = ends[1]
        let source = DispatchSource.makeReadSource(fileDescriptor: input, queue: .global())
        source.setEventHandler { [weak self] in
            var byte: UInt8 = 0
            if read(input, &byte, 1) == 1 { self?.interrupt(Int32(byte)) }
        }
        source.resume()
        self.source = source
        // A parent may have started this process with them blocked, and then
        // no handler runs.
        var unblocked = sigset_t()
        sigemptyset(&unblocked)
        sigaddset(&unblocked, SIGINT)
        sigaddset(&unblocked, SIGTERM)
        pthread_sigmask(SIG_UNBLOCK, &unblocked, nil)
        for number in [SIGINT, SIGTERM] {
            signal(number) { received in
                var byte = UInt8(truncatingIfNeeded: received)
                _ = write(interruptPipe, &byte, 1)
            }
        }
    }

    private func interrupt(_ number: Int32) {
        lock.lock()
        if signalNumber == nil { signalNumber = number }
        let active = Array(processes.values)
        lock.unlock()
        for process in active where process.isRunning {
            process.terminate()
        }
    }

    public var interruptedSignal: Int32? {
        lock.lock()
        defer { lock.unlock() }
        return signalNumber
    }

    public func check() throws {
        if let signal = interruptedSignal {
            throw BuildError.cancelled(signal)
        }
    }

    func register(_ process: Process) {
        lock.lock()
        processes[ObjectIdentifier(process)] = process
        let cancelled = signalNumber != nil
        lock.unlock()
        if cancelled, process.isRunning { process.terminate() }
    }

    func unregister(_ process: Process) {
        lock.lock()
        processes.removeValue(forKey: ObjectIdentifier(process))
        lock.unlock()
    }
}

/// A located Clang binary.
public struct ResolvedClang: Sendable {
    /// Absolute path of the Clang binary to invoke.
    public let path: String
    /// True when the path came from `--clang` rather than PATH lookup.
    public let fromExplicitFlag: Bool

    public init(path: String, fromExplicitFlag: Bool) {
        self.path = path
        self.fromExplicitFlag = fromExplicitFlag
    }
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

/// The oldest macOS that the compiler, the programs that it builds and the
/// packages that it writes run on.
public let oldestMacOS = "26.0"

/// The target of a build that names none, for a Clang that targets `triple`.
/// On macOS the programs run on `oldestMacOS`, whichever macOS builds them,
/// unless `MACOSX_DEPLOYMENT_TARGET` says otherwise.
public func defaultTarget(
    _ triple: String, environment: [String: String] = ProcessInfo.processInfo.environment
) -> String {
    guard triple.contains("-apple-darwin") || triple.contains("-apple-macos") else { return triple }
    let asked = environment["MACOSX_DEPLOYMENT_TARGET"] ?? ""
    return triple.prefix { $0 != "-" } + "-apple-macosx" + (asked.isEmpty ? oldestMacOS : asked)
}

/// The Apple SDK flag a target needs (iOS device or simulator). macOS uses
/// the host SDK that the system Clang driver selects itself.
public func targetSDKFlags(_ target: String) -> [String] {
    guard target.contains("-apple-ios") else { return [] }
    let sdk = target.contains("-simulator") ? "iphonesimulator" : "iphoneos"
    guard let path = try? captureOutput("/usr/bin/xcrun", ["--sdk", sdk, "--show-sdk-path"])
        .trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty
    else { return [] }
    return ["-isysroot", path]
}

/// First executable named `name` on PATH, or nil.
public func findOnPath(_ name: String) -> String? {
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

extension Process {
    /// Starts the process and returns what waits for its end. `waitUntilExit`
    /// runs the run loop until it notices, which is some 75 ms after the child
    /// ended; the termination handler runs at once.
    public func start() throws -> () -> Void {
        let exited = DispatchSemaphore(value: 0)
        terminationHandler = { _ in exited.signal() }
        try run()
        return { exited.wait() }
    }
}

/// Run `path` with `args`, capturing merged stdout+stderr.
/// The pipe is drained while the child runs, so a child that writes more than
/// the pipe buffer cannot deadlock before exit. An optional timeout kills a
/// child that does not finish in time. Throws on launch failure, timeout or
/// nonzero exit.
public func captureOutput(
    _ path: String, _ args: [String], environment: [String: String]? = nil,
    timeout: TimeInterval? = nil
) throws -> String {
    guard let trace = BuildTrace.shared else {
        return try capturedOutput(path, args, environment: environment, timeout: timeout)
    }
    return try trace.span("process", path, args) {
        try capturedOutput(path, args, environment: environment, timeout: timeout)
    }
}

private func capturedOutput(
    _ path: String, _ args: [String], environment: [String: String]?, timeout: TimeInterval?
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
        BuildCancellation.shared.register(process)
        defer { BuildCancellation.shared.unregister(process) }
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
            if BuildCancellation.shared.interruptedSignal != nil {
                throw BuildError.cancelled(BuildCancellation.shared.interruptedSignal!)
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

    let wait = try process.start()
    BuildCancellation.shared.register(process)
    defer { BuildCancellation.shared.unregister(process) }
    // Read to EOF before waiting: the child blocks on write once the pipe
    // buffer (64 KiB on macOS) is full.
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    wait()
    if BuildCancellation.shared.interruptedSignal != nil {
        throw BuildError.cancelled(BuildCancellation.shared.interruptedSignal!)
    }
    guard process.terminationStatus == 0 else {
        throw ClangError.commandFailed(command, process.terminationStatus)
    }
    return String(data: data, encoding: .utf8) ?? ""
}
