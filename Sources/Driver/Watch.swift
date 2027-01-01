import Foundation

#if canImport(Darwin)
import Darwin
import Dispatch
#elseif canImport(Glibc)
import Glibc
import Dispatch
import BuildSupport
#endif

/// One file's identity in a watch snapshot. Directory timestamps are
/// deliberately not included: replacing an ignored output beside watched
/// sources would otherwise look like a source change.
enum WatchEntryKind: Int, Sendable {
    case missing = 0
    case file = 1
    case directory = 2
}

struct WatchEntryStamp: Equatable, Sendable {
    var kind: WatchEntryKind
    var size: UInt64
    var mtimeNanoseconds: Int64
    var inode: UInt64
}

struct WatchSnapshot: Equatable, Sendable {
    var entries: [String: WatchEntryStamp]
}

/// Polling snapshot of watched input files and directories. Portable across
/// macOS and Linux, and deterministic enough to test without filesystem
/// notification races.
struct FileTreeWatcher: Sendable {
    private let roots: [String]
    private let excludedFiles: Set<String>
    private let excludedDirectories: [String]

    init(
        paths: [String], excludingFiles: [String] = [], excludingDirectories: [String] = []
    ) {
        var seen = Set<String>()
        roots = paths.map { Self.normalize($0) }.filter { seen.insert($0).inserted }
        excludedFiles = Set(excludingFiles.map { Self.normalize($0) })
        excludedDirectories = excludingDirectories.map { Self.normalize($0) }
            .filter { !$0.isEmpty }
    }

    var rootPaths: [String] { roots }

    static func normalize(_ path: String) -> String {
        // Match the real-path form Build uses for `-o`, so an output inside a
        // watched directory under a symlink (e.g. macOS `/tmp`) is excluded.
        canonicalOutputPath(path)
    }

    private func isExcluded(_ path: String) -> Bool {
        if excludedFiles.contains(path) { return true }
        for directory in excludedDirectories {
            if path == directory || path.hasPrefix(directory + "/") { return true }
        }
        return false
    }

    private func stamp(for path: String) -> WatchEntryStamp {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDirectory) else {
            return WatchEntryStamp(kind: .missing, size: 0, mtimeNanoseconds: 0, inode: 0)
        }
        if isDirectory.boolValue {
            return WatchEntryStamp(kind: .directory, size: 0, mtimeNanoseconds: 0, inode: 0)
        }
        guard let attributes = try? fm.attributesOfItem(atPath: path) else {
            return WatchEntryStamp(kind: .missing, size: 0, mtimeNanoseconds: 0, inode: 0)
        }
        let type = attributes[.type] as? FileAttributeType
        if type == .typeDirectory {
            return WatchEntryStamp(kind: .directory, size: 0, mtimeNanoseconds: 0, inode: 0)
        }
        let size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
        let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let mtime: Int64
        if let date = attributes[.modificationDate] as? Date {
            mtime = Int64((date.timeIntervalSince1970 * 1_000_000_000).rounded())
        } else {
            mtime = 0
        }
        return WatchEntryStamp(kind: .file, size: size, mtimeNanoseconds: mtime, inode: inode)
    }

    func snapshot() -> WatchSnapshot {
        var entries: [String: WatchEntryStamp] = [:]
        let fm = FileManager.default
        for root in roots where !isExcluded(root) {
            entries[root] = stamp(for: root)
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: root, isDirectory: &isDirectory), isDirectory.boolValue else {
                continue
            }
            let rootURL = URL(fileURLWithPath: root, isDirectory: true)
            guard let enumerator = fm.enumerator(
                at: rootURL, includingPropertiesForKeys: nil, options: [],
                errorHandler: { _, _ in true })
            else { continue }
            for case let url as URL in enumerator {
                let path = Self.normalize(url.path)
                if isExcluded(path) {
                    enumerator.skipDescendants()
                    continue
                }
                entries[path] = stamp(for: path)
            }
        }
        return WatchSnapshot(entries: entries)
    }

    func hasChanges(since previous: WatchSnapshot) -> Bool {
        snapshot() != previous
    }
}

/// A built executable launched by the watch session. Terminating a process
/// waits for it to exit (then escalates) so a restart never overlaps an old
/// server with the new one.
final class WatchChild: @unchecked Sendable {
    private var process: Process?

    var pid: Int32? { process?.processIdentifier }
    var isRunning: Bool { process?.isRunning ?? false }

    @discardableResult
    func start(executable: URL, arguments: [String]) throws -> Int32 {
        let child = Process()
        child.executableURL = executable
        child.arguments = arguments
        child.standardInput = FileHandle.standardInput
        child.standardOutput = FileHandle.standardOutput
        child.standardError = FileHandle.standardError
        try child.run()
        process = child
        return child.processIdentifier
    }

    /// Terminate the child, giving it `grace` seconds before SIGKILL.
    func stop(grace: TimeInterval = 1.0) {
        guard let child = process else { return }
        if child.isRunning {
            child.terminate()
            let deadline = Date().addingTimeInterval(max(0, grace))
            while child.isRunning && Date() < deadline {
                usleep(10_000)
            }
            if child.isRunning {
                kill(child.processIdentifier, SIGKILL)
            }
        }
        child.waitUntilExit()
        process = nil
    }

    func waitUntilExit() -> Int32 {
        guard let child = process else { return 0 }
        child.waitUntilExit()
        let status = child.terminationStatus
        process = nil
        return status
    }
}

final class WatchSignalState: @unchecked Sendable {
    private let lock = NSLock()
    private var sources: [DispatchSourceSignal] = []
    private var requested = false

    var stopped: Bool {
        lock.withLock { requested }
    }

    func install() {
        for number in [SIGINT, SIGTERM] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(
                signal: number, queue: DispatchQueue.global(qos: .utility))
            source.setEventHandler { [weak self] in
                guard let self else { return }
                self.lock.withLock { self.requested = true }
            }
            source.resume()
            sources.append(source)
        }
    }

    func uninstall() {
        for source in sources { source.cancel() }
        sources.removeAll()
        signal(SIGINT, SIG_DFL)
        signal(SIGTERM, SIG_DFL)
    }
}

/// Options for one watch/dev session. `build` is the normal build request;
/// `programArguments` are passed to the built executable after `--`.
public struct WatchRequest: Sendable {
    public var build: BuildRequest
    public var debounce: TimeInterval
    public var pollInterval: TimeInterval
    public var run: Bool
    public var restart: Bool
    public var once: Bool
    public var programArguments: [String]
    public var stopTimeout: TimeInterval

    public init(
        build: BuildRequest, debounce: TimeInterval = 0.15, pollInterval: TimeInterval = 0.1,
        run: Bool = true, restart: Bool = false, once: Bool = false,
        programArguments: [String] = [], stopTimeout: TimeInterval = 1.0
    ) {
        self.build = build
        self.debounce = debounce
        self.pollInterval = pollInterval
        self.run = run
        self.restart = restart
        self.once = once
        self.programArguments = programArguments
        self.stopTimeout = stopTimeout
    }
}

private func watchErrorText(_ error: Error) -> String {
    let text = String(describing: error)
    return text.hasSuffix("\n") ? text : text + "\n"
}

private func formatSeconds(_ seconds: TimeInterval) -> String {
    String(format: "%.2f", seconds)
}

/// Build once and then rebuild after settled changes to the watched inputs.
/// A failed rebuild never replaces or stops the last running executable; a
/// running program is only restarted after a successful rebuild when
/// `--restart` was requested.
public func runWatch(_ request: WatchRequest) -> Int32 {
    let build = request.build
    let output = FileTreeWatcher.normalize(build.output)
    var excludedFiles = [output]
    if let stats = build.statsJson { excludedFiles.append(stats) }
    var excludedDirectories: [String] = []
    if let cache = build.cacheDir { excludedDirectories.append(cache) }

    let watcher = FileTreeWatcher(
        paths: build.inputs + build.libs + build.reflectionConfig,
        excludingFiles: excludedFiles, excludingDirectories: excludedDirectories)
    let signals = WatchSignalState()
    signals.install()
    defer { signals.uninstall() }
    let child = WatchChild()
    defer { child.stop(grace: request.stopTimeout) }

    let outputURL = URL(fileURLWithPath: output)
    var launchedOnce = false
    var reportedExit = false
    var buildNumber = 0

    func startProgram() {
        do {
            let pid = try child.start(
                executable: outputURL, arguments: request.programArguments)
            launchedOnce = true
            reportedExit = false
            writeStandardError(
                "spacebound: watch: started \(outputURL.path) (pid \(pid))\n")
        } catch {
            writeStandardError(
                "spacebound: watch: cannot start \(outputURL.path): \(error)\n")
        }
    }

    func handleProgramAfterBuild() {
        guard request.run else { return }
        if request.restart {
            if child.isRunning {
                let old = child.pid ?? 0
                child.stop(grace: request.stopTimeout)
                writeStandardError("spacebound: watch: stopped process \(old)\n")
            }
            startProgram()
        } else if !launchedOnce {
            startProgram()
        } else if child.isRunning {
            writeStandardError(
                "spacebound: watch: restart disabled; keeping process \(child.pid ?? 0)\n")
        } else {
            writeStandardError(
                "spacebound: watch: restart disabled; previous program has exited\n")
        }
    }

    @discardableResult
    func buildOnce() -> Bool {
        buildNumber += 1
        let started = Date()
        do {
            try runBuild(build)
            let elapsed = Date().timeIntervalSince(started)
            writeStandardError(
                "spacebound: watch: build \(buildNumber) succeeded in \(formatSeconds(elapsed)) s\n")
            return true
        } catch {
            writeStandardError(watchErrorText(error))
            let suffix: String
            if request.run, child.isRunning, let pid = child.pid {
                suffix = "keeping previous process \(pid)"
            } else {
                suffix = "waiting for changes"
            }
            writeStandardError(
                "spacebound: watch: build \(buildNumber) failed; \(suffix)\n")
            return false
        }
    }

    var baseline = watcher.snapshot()
    writeStandardError(
        "spacebound: watch: watching \(watcher.rootPaths.count) input path(s) "
            + "(debounce \(Int((request.debounce * 1000).rounded())) ms, "
            + "poll \(Int((request.pollInterval * 1000).rounded())) ms)\n")

    if buildOnce() {
        if request.once {
            guard request.run else { return 0 }
            startProgram()
            while child.isRunning && !signals.stopped {
                usleep(20_000)
            }
            if signals.stopped {
                child.stop(grace: request.stopTimeout)
                return 0
            }
            let status = child.waitUntilExit()
            return status == 0 ? 0 : 1
        }
        if !signals.stopped { handleProgramAfterBuild() }
    } else if request.once {
        return 1
    }

    var pendingSnapshot: WatchSnapshot?
    var lastChange = Date()
    while !signals.stopped {
        let now = Date()
        let current = watcher.snapshot()
        if current != baseline {
            if pendingSnapshot != current {
                pendingSnapshot = current
                lastChange = now
            } else if now.timeIntervalSince(lastChange) >= request.debounce {
                baseline = current
                pendingSnapshot = nil
                lastChange = now
                if buildOnce(), !signals.stopped {
                    handleProgramAfterBuild()
                }
            }
        } else {
            pendingSnapshot = nil
            lastChange = now
        }
        if request.run, launchedOnce, !reportedExit, !child.isRunning {
            reportedExit = true
            writeStandardError("spacebound: watch: program exited\n")
        }
        Thread.sleep(forTimeInterval: max(0.005, request.pollInterval))
    }
    child.stop(grace: request.stopTimeout)
    return 0
}
