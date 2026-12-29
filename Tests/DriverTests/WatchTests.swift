import Foundation
import SpaceboundTestSupport
import Testing

@testable import Driver

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

private func watchSpacebound() -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent(".build/debug/spacebound")
}

private func watchClass(version: String) -> Data {
    let asm = Asm()
    let out = asm.fieldref(
        owner: "java/lang/System", name: "out", desc: "Ljava/io/PrintStream;")
    let println = asm.methodref(
        owner: "java/io/PrintStream", name: "println", desc: "(Ljava/lang/String;)V")
    let sleep = asm.methodref(owner: "java/lang/Thread", name: "sleep", desc: "(J)V")
    let text = asm.string(version)
    func u16(_ value: Int) -> [UInt8] { [UInt8(value >> 8), UInt8(value & 0xFF)] }

    var code: [UInt8] = [0xB2]
    code += u16(out)
    code += [0x13]
    code += u16(text)
    code += [0xB6]
    code += u16(println)
    let loop = code.count
    code += [0x0A]  // lconst_1
    code += [0xB8]
    code += u16(sleep)
    let branch = code.count
    let offset = Int16(loop - branch)
    code += [0xA7]
    code += u16(Int(UInt16(bitPattern: offset)))
    code += [0xB1]
    return asm.buildData(
        thisClass: "WatchMain",
        methods: [
            Asm.AsmMethod(
                access: 0x0009, name: "main", desc: "([Ljava/lang/String;)V",
                maxStack: 2, maxLocals: 1, code: code)
        ])
}

private func echoArgsClass() -> Data {
    let asm = Asm()
    let out = asm.fieldref(
        owner: "java/lang/System", name: "out", desc: "Ljava/io/PrintStream;")
    let println = asm.methodref(
        owner: "java/io/PrintStream", name: "println", desc: "(Ljava/lang/String;)V")
    func u16(_ value: Int) -> [UInt8] { [UInt8(value >> 8), UInt8(value & 0xFF)] }
    var code: [UInt8] = [0xB2]
    code += u16(out)
    code += [0x2A, 0x03, 0x32]  // aload_0; iconst_0; aaload
    code += [0xB6]
    code += u16(println)
    code.append(0xB1)
    return asm.buildData(
        thisClass: "EchoArgs",
        methods: [
            Asm.AsmMethod(
                access: 0x0009, name: "main", desc: "([Ljava/lang/String;)V",
                maxStack: 3, maxLocals: 1, code: code)
        ])
}

private func writeClass(_ data: Data, to url: URL) throws {
    try data.write(to: url, options: .atomic)
}

private func startWatch(
    _ spacebound: URL, _ arguments: [String], log: URL
) throws -> Process {
    FileManager.default.createFile(atPath: log.path, contents: nil)
    let handle = try FileHandle(forWritingTo: log)
    let process = Process()
    process.executableURL = spacebound
    process.arguments = ["watch", "--dev", "--no-default-jdk"] + arguments
    process.standardInput = try FileHandle(forReadingFrom: URL(fileURLWithPath: "/dev/null"))
    process.standardOutput = handle
    process.standardError = handle
    try process.run()
    try? handle.close()
    return process
}

private func watchLog(_ url: URL) -> String {
    (try? String(contentsOf: url, encoding: .utf8)) ?? ""
}

@discardableResult
private func waitForWatch(
    _ needle: String, in log: URL, process: Process, timeout: TimeInterval = 15
) -> String {
    let deadline = Date().addingTimeInterval(timeout)
    var contents = watchLog(log)
    while Date() < deadline {
        contents = watchLog(log)
        if contents.contains(needle) { return contents }
        if !process.isRunning {
            contents = watchLog(log)
            if contents.contains(needle) { return contents }
            break
        }
        usleep(20_000)
    }
    return watchLog(log)
}

private func stopWatch(_ process: Process) {
    if process.isRunning {
        process.terminate()
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning && Date() < deadline {
            usleep(10_000)
        }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
    }
    process.waitUntilExit()
}

private func waitUntilDead(_ pid: Int32, timeout: TimeInterval = 3) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if kill(pid, 0) != 0 { return true }
        usleep(20_000)
    }
    return kill(pid, 0) != 0
}

private func startedPIDs(in text: String) -> [Int32] {
    text.split(separator: "\n").compactMap { line in
        guard line.contains("started ") else { return nil }
        guard let pidRange = line.range(of: "(pid ") else { return nil }
        let digits = line[pidRange.upperBound...].prefix { $0.isNumber }
        return Int32(digits)
    }
}

@Suite("Watch watcher and session")
struct WatchTests {
    @Test("FileTreeWatcher reports file changes and ignores output/cache paths")
    func watcherSnapshot() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-watch-snapshot-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("classes")
        let cache = input.appendingPathComponent(".cache")
        let output = input.appendingPathComponent("app")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        let source = input.appendingPathComponent("A.class")
        try Data([1, 2, 3]).write(to: source)
        try Data([9]).write(to: cache.appendingPathComponent("ignored.o"))
        try Data([8]).write(to: output)

        let watcher = FileTreeWatcher(
            paths: [input.path], excludingFiles: [output.path],
            excludingDirectories: [cache.path])
        let first = watcher.snapshot()
        #expect(!watcher.hasChanges(since: first))

        // Output and cache writes do not change the tracked tree.
        try Data([7, 7, 7]).write(to: output)
        try Data([1, 1, 1, 1]).write(to: cache.appendingPathComponent("ignored.o"))
        #expect(!watcher.hasChanges(since: first))

        // An input change, addition, and deletion each change the snapshot.
        try Data([4, 5, 6, 7]).write(to: source, options: .atomic)
        #expect(watcher.hasChanges(since: first))
        let second = watcher.snapshot()
        let added = input.appendingPathComponent("B.class")
        try Data([10]).write(to: added)
        #expect(watcher.hasChanges(since: second))
        let third = watcher.snapshot()
        try FileManager.default.removeItem(at: source)
        #expect(watcher.hasChanges(since: third))

        // A symlinked input directory resolves to the same canonical paths as
        // the output exclusion inside it.
        let real = root.appendingPathComponent("real")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try Data([1]).write(to: real.appendingPathComponent("A.class"))
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let symlinkedOutput = link.appendingPathComponent("app")
        let linkedWatcher = FileTreeWatcher(
            paths: [link.path], excludingFiles: [symlinkedOutput.path])
        let linkedSnapshot = linkedWatcher.snapshot()
        try Data([2, 2]).write(to: real.appendingPathComponent("app"))
        #expect(!linkedWatcher.hasChanges(since: linkedSnapshot))
    }

    @Test("Watch debounces a burst of writes into one rebuild")
    func debounce() throws {
        let spacebound = watchSpacebound()
        guard FileManager.default.fileExists(atPath: spacebound.path) else { return }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-watch-debounce-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let classes = root.appendingPathComponent("classes")
        try FileManager.default.createDirectory(at: classes, withIntermediateDirectories: true)
        let classFile = classes.appendingPathComponent("WatchMain.class")
        try writeClass(watchClass(version: "V1"), to: classFile)
        let log = root.appendingPathComponent("watch.log")
        let process = try startWatch(
            spacebound,
            ["--main-class", "WatchMain", "-o", root.appendingPathComponent("app").path,
             "--cache-dir", root.appendingPathComponent("cache").path,
             "--debounce", "300", "--poll", "20", "--no-run", classes.path],
            log: log)
        defer { stopWatch(process) }

        var contents = waitForWatch("build 1 succeeded", in: log, process: process)
        #expect(contents.contains("build 1 succeeded"), "\(contents)")

        for version in ["V2", "V3", "V4"] {
            try writeClass(watchClass(version: version), to: classFile)
            usleep(60_000)
        }
        contents = waitForWatch("build 2 succeeded", in: log, process: process)
        #expect(contents.contains("build 2 succeeded"), "\(contents)")
        usleep(500_000)
        contents = watchLog(log)
        let successes = contents.components(separatedBy: "succeeded in").count - 1
        #expect(successes == 2, "\(contents)")
    }

    @Test("Watch restarts an opted-in process and keeps it on build errors")
    func restartAndKeepPrevious() throws {
        let spacebound = watchSpacebound()
        guard FileManager.default.fileExists(atPath: spacebound.path) else { return }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-watch-restart-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let classes = root.appendingPathComponent("classes")
        try FileManager.default.createDirectory(at: classes, withIntermediateDirectories: true)
        let classFile = classes.appendingPathComponent("WatchMain.class")
        try writeClass(watchClass(version: "WATCH-V1"), to: classFile)
        let log = root.appendingPathComponent("watch.log")
        let process = try startWatch(
            spacebound,
            ["--main-class", "WatchMain", "-o", root.appendingPathComponent("app").path,
             "--cache-dir", root.appendingPathComponent("cache").path,
             "--debounce", "120", "--poll", "20", "--restart", classes.path],
            log: log)
        defer { stopWatch(process) }

        var contents = waitForWatch("WATCH-V1", in: log, process: process)
        #expect(contents.contains("WATCH-V1"), "\(contents)")
        let firstPIDs = startedPIDs(in: contents)
        #expect(firstPIDs.count == 1)
        let firstPID = try #require(firstPIDs.first)
        #expect(kill(firstPID, 0) == 0)

        // A broken class fails the build; the old process must stay alive.
        try Data("not a class".utf8).write(to: classFile, options: .atomic)
        contents = waitForWatch("build 2 failed; keeping previous process", in: log, process: process)
        #expect(contents.contains("keeping previous process \(firstPID)"), "\(contents)")
        #expect(kill(firstPID, 0) == 0)

        // Fixing it succeeds and restarts with the new executable.
        try writeClass(watchClass(version: "WATCH-V2"), to: classFile)
        contents = waitForWatch("WATCH-V2", in: log, process: process)
        #expect(contents.contains("build 3 succeeded"), "\(contents)")
        let pids = startedPIDs(in: contents)
        #expect(pids.count == 2)
        let secondPID = try #require(pids.last)
        #expect(secondPID != firstPID)
        #expect(waitUntilDead(firstPID))
        #expect(kill(secondPID, 0) == 0)
    }

    @Test("Watch keeps the running process without --restart and forwards -- arguments once")
    func optInRestartAndPassthrough() throws {
        let spacebound = watchSpacebound()
        guard FileManager.default.fileExists(atPath: spacebound.path) else { return }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-watch-optin-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let classes = root.appendingPathComponent("classes")
        try FileManager.default.createDirectory(at: classes, withIntermediateDirectories: true)
        let classFile = classes.appendingPathComponent("WatchMain.class")
        try writeClass(watchClass(version: "WATCH-V1"), to: classFile)
        let log = root.appendingPathComponent("watch.log")
        let process = try startWatch(
            spacebound,
            ["--main-class", "WatchMain", "-o", root.appendingPathComponent("app").path,
             "--cache-dir", root.appendingPathComponent("cache").path,
             "--debounce", "120", "--poll", "20", classes.path],
            log: log)
        defer { stopWatch(process) }

        var contents = waitForWatch("started ", in: log, process: process)
        let pids = startedPIDs(in: contents)
        #expect(pids.count == 1)
        let firstPID = try #require(pids.first)
        #expect(kill(firstPID, 0) == 0)

        try writeClass(watchClass(version: "WATCH-V2"), to: classFile)
        contents = waitForWatch("build 2 succeeded", in: log, process: process)
        #expect(contents.contains("restart disabled; keeping process \(firstPID)"), "\(contents)")
        #expect(startedPIDs(in: contents).count == 1)
        #expect(kill(firstPID, 0) == 0)
        stopWatch(process)
        #expect(waitUntilDead(firstPID))

        // --once runs a short program with arguments after -- and exits with it.
        let echoClasses = root.appendingPathComponent("echo")
        try FileManager.default.createDirectory(at: echoClasses, withIntermediateDirectories: true)
        try writeClass(echoArgsClass(), to: echoClasses.appendingPathComponent("EchoArgs.class"))
        let onceLog = root.appendingPathComponent("once.log")
        let once = try startWatch(
            spacebound,
            ["--main-class", "EchoArgs", "-o", root.appendingPathComponent("echo-app").path,
             "--cache-dir", root.appendingPathComponent("echo-cache").path,
             "--once", echoClasses.path, "--", "forwarded-arg"],
            log: onceLog)
        let deadline = Date().addingTimeInterval(15)
        while once.isRunning && Date() < deadline { usleep(20_000) }
        if once.isRunning { stopWatch(once) }
        #expect(once.terminationStatus == 0)
        let output = watchLog(onceLog)
        #expect(output.contains("forwarded-arg"), "\(output)")
    }

    @Test("Watch help and restart validation")
    func helpAndValidation() throws {
        let spacebound = watchSpacebound()
        guard FileManager.default.fileExists(atPath: spacebound.path) else { return }
        func run(_ arguments: [String]) throws -> (status: Int32, output: String) {
            let process = Process()
            process.executableURL = spacebound
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        }
        let help = try run(["watch", "--help"])
        #expect(help.status == 0)
        #expect(help.output.contains("--restart"))
        #expect(help.output.contains("--debounce"))
        let conflict = try run(["watch", "--no-run", "--restart", "--no-default-jdk", "missing"])
        #expect(conflict.status == 2)
        #expect(conflict.output.contains("--restart requires running"))
    }
}
