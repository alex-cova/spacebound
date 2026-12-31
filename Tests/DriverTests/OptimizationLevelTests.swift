import Cache
import BuildSupport
import Foundation
import SpaceboundTestSupport
import Testing

@testable import Driver

@Suite("Optimization level")
struct OptimizationLevelTests {
    private func compiler(
        _ level: OptimizationLevel, profile: CompilationProfile = .standard,
        clang: String = "clang", cache: ObjectCache? = nil
    ) throws -> ObjectCompiler {
        try ObjectCompiler(
            clang: clang, targetTriple: "test", optimization: level, keyPrefix: ["v"], cache: cache,
            codegenProfile: profile)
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

    @Test("The Java IR follows the level unless the request chooses")
    func javaIRDefault() {
        #expect(!BuildRequest(output: "a", runtimeDir: "r", inputs: []).javaIR)
        #expect(BuildRequest(output: "a", runtimeDir: "r", inputs: [], optimization: .speed).javaIR)
        #expect(BuildRequest(output: "a", runtimeDir: "r", inputs: [], optimization: .none, javaIR: true).javaIR)
        #expect(!BuildRequest(output: "a", runtimeDir: "r", inputs: [], optimization: .speed, javaIR: false).javaIR)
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

    @Test("A build that names no target runs on the oldest macOS that is supported")
    func defaultTargets() {
        #expect(defaultTarget("arm64-apple-darwin27.3.0", environment: [:]) == "arm64-apple-macosx26.0")
        #expect(
            defaultTarget("x86_64-apple-macosx27.0", environment: ["MACOSX_DEPLOYMENT_TARGET": "15.0"])
                == "x86_64-apple-macosx15.0")
        #expect(defaultTarget("aarch64-unknown-linux-gnu", environment: [:]) == "aarch64-unknown-linux-gnu")
    }

    @Test("Levels never share a cache key")
    func cacheKeys() throws {
        for language in [ObjectCompiler.Language.ir, .c] {
            let none = try compiler(.none).digest(language: language, key: ["k"])
            let speed = try compiler(.speed).digest(language: language, key: ["k"])
            #expect(none != speed)
        }
    }

    @Test("The runtime is optimized at every level, the launcher follows -O")
    func runtimeFlags() throws {
        for level in OptimizationLevel.allCases {
            let runtime = try compiler(level).optimizationFlags(for: .runtime)
            let launcher = try compiler(level).optimizationFlags(for: .c)
            #expect(runtime == OptimizationLevel.speed.cFlags)
            #expect(launcher == level.cFlags)
        }
        // So the runtime object of a -O0 build is the one of a -O2 build.
        let none = try compiler(.none).digest(language: .runtime, key: ["k"])
        let release = try compiler(.speed, profile: .release).digest(language: .runtime, key: ["k"])
        #expect(none == release)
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
        func stamp(_ level: OptimizationLevel, profile: CompilationProfile = .standard) -> String {
            renderLinkStamp(
                target: "t", abi: 1, version: "v", clang: "clang", optimization: level, output: "o",
                linkerFlags: ["-Wl,-dead_strip"], modules: ["m"], runtime: "r", launcher: "l", archives: [],
                profile: profile)
        }
        #expect(stamp(.none) != stamp(.speed))
        #expect(stamp(.speed) == stamp(.speed))
        #expect(stamp(.none) != stamp(.none, profile: .development))
        #expect(stamp(.speed) != stamp(.speed, profile: .release))
        #expect(stamp(.none, profile: .development) != stamp(.none, profile: .release))
    }

    @Test("Profiles: defaults, stack allocation pass and cache identity")
    func profiles() throws {
        #expect(CompilationProfile.standard.defaultOptimization == .none)
        #expect(CompilationProfile.development.defaultOptimization == .none)
        #expect(CompilationProfile.release.defaultOptimization == .speed)
        #expect(CompilationProfile.standard.runsStackAllocationAnalysis)
        #expect(CompilationProfile.development.runsStackAllocationAnalysis == false)
        #expect(CompilationProfile.release.runsStackAllocationAnalysis)
        for profile in CompilationProfile.allCases {
            let ir = try compiler(.none, profile: profile).digest(language: .ir, key: ["k"])
            let c = try compiler(.none, profile: profile).digest(language: .c, key: ["k"])
            for other in CompilationProfile.allCases where other != profile {
                let otherIR = try compiler(.none, profile: other).digest(language: .ir, key: ["k"])
                let otherC = try compiler(.none, profile: other).digest(language: .c, key: ["k"])
                #expect(ir != otherIR)
                // The C runtime does not depend on the codegen profile.
                #expect(c == otherC)
            }
        }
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
