import Cache
import Foundation
import SpaceboundTestSupport
import Testing

@testable import Driver

@Suite("Optimization level")
struct OptimizationLevelTests {
    private func compiler(
        _ level: OptimizationLevel, clang: String = "clang", cache: ObjectCache? = nil
    ) -> ObjectCompiler {
        ObjectCompiler(
            clang: clang, targetTriple: "test", optimization: level, keyPrefix: ["v"], cache: cache)
    }

    @Test("Requests default to -O0")
    func defaults() {
        #expect(BuildRequest(output: "a", runtimeDir: "r", inputs: []).optimization == .none)
        #expect(LibRequest(runtimeDir: "r", inputs: []).optimization == .none)
        #expect(OptimizationLevel.none.irFlags == ["-O0", "-ffunction-sections"])
        #expect(
            OptimizationLevel.none.cFlags
                == ["-O0", "-ffunction-sections", "-fdata-sections", "-fno-omit-frame-pointer", "-fno-unwind-tables",
                    "-fno-asynchronous-unwind-tables"])
    }

    @Test("-O2 keeps the C runtime's aliasing, overflow, and rounding rules")
    func speedFlags() {
        #expect(OptimizationLevel.speed.irFlags == ["-O2", "-ffunction-sections"])
        let c = OptimizationLevel.speed.cFlags
        #expect(c.first == "-O2")
        for flag in [
            "-ffunction-sections", "-fno-strict-aliasing", "-fwrapv", "-ffp-contract=off",
            "-fno-unwind-tables", "-fno-asynchronous-unwind-tables",
        ] {
            #expect(c.contains(flag))
        }
    }

    @Test("The linker leaves out what nothing refers to")
    func unusedCode() {
        #expect(unusedCodeFlags(targetTriple: "x86_64-unknown-linux-gnu") == ["-Wl,--gc-sections", "-Wl,-s", "-lm"])
        #expect(
            unusedCodeFlags(targetTriple: "arm64-apple-macosx15.0.0")
                == ["-Wl,-dead_strip", "-Wl,-no_exported_symbols", "-Wl,-x"])
    }

    @Test("Levels never share a cache key")
    func cacheKeys() {
        for language in [ObjectCompiler.Language.ir, .c] {
            #expect(
                compiler(.none).digest(language: language, key: ["k"])
                    != compiler(.speed).digest(language: language, key: ["k"]))
        }
    }

    @Test("A cached -O0 object is not reused at -O2")
    func cachedObjects() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-opt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let clang = try Clang.resolve(explicitPath: nil).path
        let cache = try ObjectCache(dir: dir.appendingPathComponent("cache").path)
        let source = dir.appendingPathComponent("f.c")
        // `__OPTIMIZE__` is defined only when Clang optimizes.
        let text = """
            #ifdef __OPTIMIZE__
            int optimized(void) { return 1; }
            #else
            int plain(void) { return 0; }
            #endif
            """
        try text.write(to: source, atomically: true, encoding: .utf8)
        func build(_ level: OptimizationLevel) throws -> (hit: Bool, object: Data) {
            let output = dir.appendingPathComponent("f\(level.rawValue).o")
            let hit = try compiler(level, clang: clang, cache: cache).compile(
                language: .c, key: ["file", text],
                args: ["-c", source.path, "-o", output.path], output: output)
            return (hit, try Data(contentsOf: output))
        }
        let plain = try build(.none)
        let optimized = try build(.speed)
        #expect(!plain.hit)
        #expect(!optimized.hit)
        #expect(plain.object.range(of: Data("optimized".utf8)) == nil)
        #expect(optimized.object.range(of: Data("optimized".utf8)) != nil)
        #expect(try build(.none).hit)
        #expect(try build(.speed).hit)
    }

    @Test("Changing the level invalidates the link stamp")
    func linkStamp() {
        func stamp(_ level: OptimizationLevel) -> String {
            renderLinkStamp(
                target: "t", abi: 1, version: "v", clang: "clang", optimization: level, output: "o",
                linkerFlags: ["-Wl,-dead_strip"], modules: ["m"], runtime: "r", launcher: "l", archives: [])
        }
        #expect(stamp(.none) != stamp(.speed))
        #expect(stamp(.speed) == stamp(.speed))
    }

    /// Builds the same class to the same output at both levels, sharing one
    /// cache. Like the other tests that drive the executable, this does
    /// nothing until `swift build` has produced it.
    @Test("-O2 rebuilds and relinks, and divides MIN_VALUE by -1 like the JVM")
    func commandLine() throws {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let spacebound = repo.appendingPathComponent(".build/debug/spacebound")
        guard FileManager.default.fileExists(atPath: spacebound.path) else { return }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-opt-\(UUID().uuidString)")
        let classes = dir.appendingPathComponent("classes")
        try FileManager.default.createDirectory(at: classes, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Self.divisionClass().write(to: classes.appendingPathComponent("DivMin.class"))
        let output = dir.appendingPathComponent("app")
        let statsURL = dir.appendingPathComponent("stats.json")

        func run(_ path: String, _ args: [String]) throws -> (status: Int32, output: String) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = args
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        }
        func build(_ flags: [String]) throws -> [String: Any] {
            let result = try run(
                spacebound.path,
                ["build", "--no-default-jdk", "--main-class", "DivMin", "-o", output.path,
                 "--cache-dir", dir.appendingPathComponent("cache").path,
                 "--stats-json", statsURL.path] + flags + [classes.path])
            #expect(result.status == 0, "\(result.output)")
            return try JSONSerialization.jsonObject(with: Data(contentsOf: statsURL)) as! [String: Any]
        }

        for (flags, level) in [([], "0"), (["-O2"], "2"), (["--opt-level", "0"], "0")] {
            let stats = try build(flags)
            #expect(stats["opt_level"] as? String == level)
            #expect(stats["link_skipped"] as? Bool == false)
            #expect(try run(output.path, []).output == "-2147483648\n0\n")
        }
        #expect(try run(spacebound.path, ["build", "-O3", classes.path]).status == 2)
    }

    /// `main` prints `MIN_VALUE / -1` and `MIN_VALUE % -1` from locals.
    private static func divisionClass() -> Data {
        let asm = Asm()
        let out = asm.fieldref(owner: "java/lang/System", name: "out", desc: "Ljava/io/PrintStream;")
        let println = asm.methodref(owner: "java/io/PrintStream", name: "println", desc: "(I)V")
        func u16(_ v: Int) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xFF)] }
        // 1 << 31; istore_1; iconst_m1; istore_2
        var code: [UInt8] = [0x04, 0x10, 31, 0x78, 0x3C, 0x02, 0x3D]
        for divide: UInt8 in [0x6C, 0x70] {  // idiv, irem
            code += [0xB2]
            code += u16(out)
            code += [0x1B, 0x1C, divide, 0xB6]
            code += u16(println)
        }
        code.append(0xB1)
        return asm.buildData(
            thisClass: "DivMin",
            methods: [
                Asm.AsmMethod(
                    access: 0x0009, name: "main", desc: "([Ljava/lang/String;)V",
                    maxStack: 3, maxLocals: 3, code: code),
            ])
    }
}
