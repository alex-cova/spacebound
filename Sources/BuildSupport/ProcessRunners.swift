import Foundation

/// Arguments in the form of a file that Clang reads with `@`.
/// The text as the contents of a C string literal.
public func cEscape(_ text: String) -> String {
    text.utf8.map { byte in
        switch byte {
        case 0x20 ..< 0x7F where byte != 0x22 && byte != 0x5C && byte != 0x3F: String(UnicodeScalar(byte))
        default: "\\" + String(repeating: "0", count: byte < 8 ? 2 : byte < 64 ? 1 : 0) + String(byte, radix: 8)
        }
    }.joined()
}

public func responseFile(_ args: [String]) -> String {
    args.map {
        "\"" + $0.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"\n"
    }.joined()
}

public func runClang(
    _ clang: String, args: [String], directory: URL? = nil, commandSummary: String? = nil
) throws {
    if let trace = BuildTrace.shared {
        try trace.span("process", clang, args) {
            try runClangProcess(clang, args: args, directory: directory, commandSummary: commandSummary)
        }
    } else {
        try runClangProcess(clang, args: args, directory: directory, commandSummary: commandSummary)
    }
}

private func runClangProcess(
    _ clang: String, args: [String], directory: URL?, commandSummary: String?
) throws {
    try BuildCancellation.shared.check()
    let process = Process()
    process.executableURL = URL(fileURLWithPath: clang)
    process.arguments = args
    process.currentDirectoryURL = directory
    // On macOS, a process gets at most 4,096 arguments. A large program has
    // an object file for each of its classes.
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("spacebound-args-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: file) }
    let argumentBytes = args.reduce(0) { $0 + $1.utf8.count + 1 }
    if args.count > 1000 || argumentBytes > 64_000 {
        try responseFile(args).write(to: file, atomically: true, encoding: .utf8)
        process.arguments = ["@" + file.path]
    }
    let pipe = Pipe()
    // A worker thread runs one job after another and drains no autorelease
    // pool, so the pipe would stay open until the build ends.
    defer { try? pipe.fileHandleForReading.close() }
    process.standardOutput = pipe
    process.standardError = pipe
    let summary = commandSummary ?? ([clang] + args).joined(separator: " ")
    let wait: () -> Void
    do {
        wait = try process.start()
    } catch {
        throw BuildError.clangFailed(command: summary, output: "\(error)")
    }
    BuildCancellation.shared.register(process)
    defer { BuildCancellation.shared.unregister(process) }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    wait()
    if let signal = BuildCancellation.shared.interruptedSignal {
        throw BuildError.cancelled(signal)
    }
    if process.terminationStatus != 0 {
        let output = String(data: data, encoding: .utf8) ?? ""
        // Put the linker/compiler diagnostic first, then a bounded command
        // summary instead of megabytes of object paths.
        throw BuildError.clangFailed(command: summary, output: output)
    }
}


/// Makes every symbol that an ELF object defines local to it, but for those
/// that a file names, one on each line.
public func keepGlobalSymbols(_ object: String, listedIn list: String) throws {
    var missing = ""
    // llvm-objcopy also reads objects of other processors.
    for tool in ["llvm-objcopy", "objcopy"] {
        try BuildCancellation.shared.check()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [tool, "--keep-global-symbols=\(list)", object]
        let pipe = Pipe()
        defer { try? pipe.fileHandleForReading.close() }
        process.standardOutput = pipe
        process.standardError = pipe
        let wait: () -> Void
        do {
            wait = try process.start()
        } catch {
            throw BuildError.objcopyFailed(output: "\(error)")
        }
        BuildCancellation.shared.register(process)
        defer { BuildCancellation.shared.unregister(process) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        wait()
        if let signal = BuildCancellation.shared.interruptedSignal {
            throw BuildError.cancelled(signal)
        }
        let output = String(data: data, encoding: .utf8) ?? ""
        if process.terminationStatus == 0 { return }
        // The status of env for a program that it doesn't find.
        guard process.terminationStatus == 127 else { throw BuildError.objcopyFailed(output: output) }
        missing += output
    }
    throw BuildError.objcopyFailed(output: "needs llvm-objcopy or objcopy on PATH\n" + missing)
}

public func runAr(archive: String, objects: [String]) throws {
    // A large dependency pack can have many thousands of objects; keep each
    // ar invocation well below the platform argument-length limit.
    let chunkSize = 400
    var start = 0
    repeat {
        let end = min(objects.count, start + chunkSize)
        let chunk = Array(objects[start ..< end])
        let command = ["ar", "rcs", archive] + chunk
        try BuildCancellation.shared.check()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = command
        // Member mtimes would make the archive, and so its recorded digest,
        // differ between identical builds.
        var environment = ProcessInfo.processInfo.environment
        environment["ZERO_AR_DATE"] = "1"
        process.environment = environment
        let pipe = Pipe()
        defer { try? pipe.fileHandleForReading.close() }
        process.standardOutput = pipe
        process.standardError = pipe
        let wait: () -> Void
        do {
            wait = try process.start()
        } catch {
            throw BuildError.arFailed(command: command.joined(separator: " "), output: "\(error)")
        }
        BuildCancellation.shared.register(process)
        defer { BuildCancellation.shared.unregister(process) }
        // Drain the pipe before waiting so warnings larger than the pipe
        // buffer cannot deadlock the child.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        wait()
        if let signal = BuildCancellation.shared.interruptedSignal {
            throw BuildError.cancelled(signal)
        }
        if process.terminationStatus != 0 {
            throw BuildError.arFailed(
                command: command.joined(separator: " "),
                output: String(data: data, encoding: .utf8) ?? "")
        }
        start = end
    } while start < objects.count
}

public func resolveJDKHome(explicit: String?) -> String? {
    if let explicit, !explicit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return URL(fileURLWithPath: explicit).resolvingSymlinksInPath().path
    }
    if let env = ProcessInfo.processInfo.environment["JAVA_HOME"],
        !env.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
        return URL(fileURLWithPath: env).resolvingSymlinksInPath().path
    }
    return discoverJavaHomeFromRuntime()
}

private func discoverJavaHomeFromRuntime() -> String? {
    // The JVM prints `java.class.path` from CLASSPATH; a long class path
    // makes the child produce a lot of output. Drop it from the environment
    // and drain the pipe while the child runs, with a timeout.
    var environment = ProcessInfo.processInfo.environment
    environment.removeValue(forKey: "CLASSPATH")
    guard let text = try? captureOutput(
        "/usr/bin/env", ["java", "-XshowSettings:properties", "-version"],
        environment: environment, timeout: 15)
    else { return nil }
    for line in text.split(whereSeparator: \.isNewline) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("java.home = ") else { continue }
        let home = String(trimmed.dropFirst("java.home = ".count))
            .trimmingCharacters(in: .whitespaces)
        if !home.isEmpty {
            return URL(fileURLWithPath: home).resolvingSymlinksInPath().path
        }
    }
    return nil
}

