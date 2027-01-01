import Foundation
import SpaceboundTestSupport
import Testing

@testable import Driver

@Suite("Development profile and incremental artifacts")
struct DevelopmentProfileTests {
    private static func spacebound() throws -> URL {
        try builtSpaceboundURL()
    }

    private static func run(
        _ path: String, _ args: [String], environment: [String: String]? = nil
    ) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        if let environment {
            var env = ProcessInfo.processInfo.environment
            for (key, value) in environment { env[key] = value }
            process.environment = env
        }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// `main` prints `1 << shift` divided and remainder by `-1`, from locals.
    private static func divisionClass(shift: Int = 31) -> Data {
        let asm = Asm()
        let out = asm.fieldref(owner: "java/lang/System", name: "out", desc: "Ljava/io/PrintStream;")
        let println = asm.methodref(owner: "java/io/PrintStream", name: "println", desc: "(I)V")
        func u16(_ v: Int) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xFF)] }
        // iconst_1; bipush shift; ishl; istore_1; iconst_m1; istore_2
        var code: [UInt8] = [0x04, 0x10, UInt8(shift), 0x78, 0x3C, 0x02, 0x3D]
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


    private static func helperClass(returnValue: Int, extraMethod: Bool) -> Data {
        var methods = [
            Asm.AsmMethod(
                access: 0x0009, name: "value", desc: "()I", maxStack: 1, maxLocals: 0,
                code: [0x10, UInt8(returnValue), 0xAC])
        ]
        if extraMethod {
            // A structural addition: not called by Main, but visible metadata.
            methods.append(Asm.AsmMethod(
                access: 0x0009, name: "added", desc: "()I", maxStack: 1, maxLocals: 0,
                code: [0x03, 0xAC]))
        }
        return Asm().buildData(thisClass: "Helper", methods: methods)
    }

    private static func callerClass() -> Data {
        let asm = Asm()
        let out = asm.fieldref(owner: "java/lang/System", name: "out", desc: "Ljava/io/PrintStream;")
        let value = asm.methodref(owner: "Helper", name: "value", desc: "()I")
        let println = asm.methodref(owner: "java/io/PrintStream", name: "println", desc: "(I)V")
        func u16(_ v: Int) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xFF)] }
        var code: [UInt8] = [0xB2]
        code += u16(out)
        code += [0xB8]
        code += u16(value)
        code += [0xB6]
        code += u16(println)
        code.append(0xB1)
        return asm.buildData(
            thisClass: "Caller",
            methods: [
                Asm.AsmMethod(
                    access: 0x0009, name: "main", desc: "([Ljava/lang/String;)V",
                    maxStack: 2, maxLocals: 1, code: code)
            ])
    }

    /// Every build waits on its main thread for `clang --version`. There,
    /// `waitUntilExit` noticed the end of a process some 75 ms late.
    @Test("A build that changes nothing does not wait long for clang")
    func unchangedBuildIsQuick() throws {
        let spacebound = try Self.spacebound()
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-quick-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let classes = dir.appendingPathComponent("classes")
        try FileManager.default.createDirectory(at: classes, withIntermediateDirectories: true)
        try Self.callerClass().write(to: classes.appendingPathComponent("Caller.class"))
        try Self.helperClass(returnValue: 7, extraMethod: false)
            .write(to: classes.appendingPathComponent("Helper.class"))
        let statsURL = dir.appendingPathComponent("stats.json")
        var toolchain: [Double] = []
        for _ in 0 ..< 6 {
            let result = try Self.run(
                spacebound.path,
                ["build", "--no-default-jdk", "--main-class", "Caller", "-o", dir.appendingPathComponent("app").path,
                 "--cache-dir", dir.appendingPathComponent("cache").path, "--stats-json", statsURL.path,
                 classes.path])
            #expect(result.status == 0, "\(result.output)")
            let stats = try JSONSerialization.jsonObject(with: Data(contentsOf: statsURL)) as! [String: Any]
            toolchain.append(((stats["seconds"] as? [String: Any])?["toolchain"] as? Double) ?? 1)
        }
        // The first build compiles. The fastest of the others says how long
        // the step takes, whatever else the computer does.
        #expect(toolchain.dropFirst().min()! < 0.06)
    }

    @Test("Cross-class dependencies: body edit reuses callers, structural edit invalidates them")
    func dependencies() throws {
        let spacebound = try Self.spacebound()
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-deps-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let classes = dir.appendingPathComponent("classes")
        try FileManager.default.createDirectory(at: classes, withIntermediateDirectories: true)
        let cache = dir.appendingPathComponent("cache")
        let output = dir.appendingPathComponent("app")
        let statsURL = dir.appendingPathComponent("stats.json")
        func build() throws -> [String: Any] {
            if FileManager.default.fileExists(atPath: statsURL.path) {
                try FileManager.default.removeItem(at: statsURL)
            }
            let result = try Self.run(
                spacebound.path,
                ["build", "--dev", "--no-default-jdk", "--main-class", "Caller", "-o", output.path,
                 "--cache-dir", cache.path, "--stats-json", statsURL.path, classes.path])
            #expect(result.status == 0, "\(result.output)")
            return try JSONSerialization.jsonObject(with: Data(contentsOf: statsURL)) as! [String: Any]
        }
        try Self.callerClass().write(to: classes.appendingPathComponent("Caller.class"))
        try Self.helperClass(returnValue: 7, extraMethod: false)
            .write(to: classes.appendingPathComponent("Helper.class"))
        let first = try build()
        #expect(first["modules_regenerated"] as? Int == 2)
        #expect(try Self.run(output.path, []).output == "7\n")

        // Body edit: only Helper's module changes; Caller's dependency metadata is unchanged.
        try Self.helperClass(returnValue: 8, extraMethod: false)
            .write(to: classes.appendingPathComponent("Helper.class"))
        let body = try build()
        #expect(body["modules_regenerated"] as? Int == 1)
        #expect(body["changed_modules"] as? [String] == ["Helper"])
        #expect((body["module_miss_reasons"] as? [String: Int])?["method body changed"] == 1)
        #expect(try Self.run(output.path, []).output == "8\n")

        // Structural edit: an added method invalidates Caller as well.
        try Self.helperClass(returnValue: 8, extraMethod: true)
            .write(to: classes.appendingPathComponent("Helper.class"))
        let structure = try build()
        #expect(structure["modules_regenerated"] as? Int == 2)
        #expect(Set(structure["changed_modules"] as? [String] ?? []) == ["Caller", "Helper"])
        let structureReasons = structure["module_miss_reasons"] as? [String: Int] ?? [:]
        #expect(structureReasons["class structure/metadata changed"] == 1)
        #expect(structureReasons["dependency changed"] == 1)
        #expect(try Self.run(output.path, []).output == "8\n")
    }

    /// `Holder` with the `int` fields `a` and `b`, and `z` before them when
    /// `inserted`. Its constructor sets `z = 99`, `a = 1` and `b = value`.
    private static func holderClass(b value: Int, inserted: Bool) -> Data {
        let asm = Asm()
        let objectInit = asm.methodref(owner: "java/lang/Object", name: "<init>", desc: "()V")
        func u16(_ v: Int) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xFF)] }
        var code: [UInt8] = [0x2A, 0xB7] + u16(objectInit)  // aload_0; invokespecial
        var fields: [Asm.AsmField] = []
        let assigned: [(name: String, value: Int)] = (inserted ? [("z", 99)] : []) + [("a", 1), ("b", value)]
        for field in assigned {
            fields.append(Asm.AsmField(name: field.name, desc: "I"))
            // aload_0; bipush value; putfield
            code += [0x2A, 0x10, UInt8(field.value), 0xB5]
            code += u16(asm.fieldref(owner: "Holder", name: field.name, desc: "I"))
        }
        code.append(0xB1)
        return asm.buildData(
            thisClass: "Holder", fields: fields,
            methods: [
                Asm.AsmMethod(
                    access: 0x0001, name: "<init>", desc: "()V", maxStack: 2, maxLocals: 1, code: code)
            ])
    }

    /// `Reader.read(Holder)` returns the holder's `b`. Its code has the offset
    /// of the field, and names no symbol of `Holder`.
    private static func readerClass(plusZero: Bool = false) -> Data {
        let asm = Asm()
        let b = asm.fieldref(owner: "Holder", name: "b", desc: "I")
        // aload_0; getfield; [iconst_0; iadd;] ireturn
        let add: [UInt8] = plusZero ? [0x03, 0x60] : []
        return asm.buildData(
            thisClass: "Reader",
            methods: [
                Asm.AsmMethod(
                    access: 0x0009, name: "read", desc: "(LHolder;)I", maxStack: 2, maxLocals: 1,
                    code: [0x2A, 0xB4, UInt8(b >> 8), UInt8(b & 0xFF)] + add + [0xAC])
            ])
    }

    /// `main` prints `Reader.read(new Holder())`.
    private static func holderMainClass() -> Data {
        let asm = Asm()
        let out = asm.fieldref(owner: "java/lang/System", name: "out", desc: "Ljava/io/PrintStream;")
        let holder = asm.klass("Holder")
        let initialize = asm.methodref(owner: "Holder", name: "<init>", desc: "()V")
        let read = asm.methodref(owner: "Reader", name: "read", desc: "(LHolder;)I")
        let println = asm.methodref(owner: "java/io/PrintStream", name: "println", desc: "(I)V")
        func u16(_ v: Int) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xFF)] }
        var code: [UInt8] = [0xB2] + u16(out)  // getstatic
        code += [0xBB] + u16(holder) + [0x59, 0xB7] + u16(initialize)  // new; dup; invokespecial
        code += [0xB8] + u16(read)  // invokestatic
        code += [0xB6] + u16(println)  // invokevirtual
        code.append(0xB1)
        return asm.buildData(
            thisClass: "HolderMain",
            methods: [
                Asm.AsmMethod(
                    access: 0x0009, name: "main", desc: "([Ljava/lang/String;)V",
                    maxStack: 3, maxLocals: 1, code: code)
            ])
    }

    @Test("Cross-class field layout: a moved field regenerates the classes that read it")
    func fieldLayoutDependencies() throws {
        let spacebound = try Self.spacebound()
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-layout-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let classes = dir.appendingPathComponent("classes")
        try FileManager.default.createDirectory(at: classes, withIntermediateDirectories: true)
        let cache = dir.appendingPathComponent("cache")
        let output = dir.appendingPathComponent("app")
        let statsURL = dir.appendingPathComponent("stats.json")
        func build(_ options: [String] = []) throws -> [String: Any] {
            if FileManager.default.fileExists(atPath: statsURL.path) {
                try FileManager.default.removeItem(at: statsURL)
            }
            let result = try Self.run(
                spacebound.path,
                ["build", "--dev", "--no-default-jdk", "--main-class", "HolderMain", "-o", output.path,
                 "--cache-dir", cache.path, "--stats-json", statsURL.path] + options + [classes.path])
            #expect(result.status == 0, "\(result.output)")
            return try JSONSerialization.jsonObject(with: Data(contentsOf: statsURL)) as! [String: Any]
        }
        let holder = classes.appendingPathComponent("Holder.class")
        try Self.readerClass().write(to: classes.appendingPathComponent("Reader.class"))
        try Self.holderMainClass().write(to: classes.appendingPathComponent("HolderMain.class"))
        try Self.holderClass(b: 2, inserted: false).write(to: holder)
        let first = try build()
        #expect(first["modules_regenerated"] as? Int == 3)
        #expect(try Self.run(output.path, []).output == "2\n")

        // A body edit keeps the layout, so the other objects are reused.
        try Self.holderClass(b: 3, inserted: false).write(to: holder)
        let body = try build()
        #expect(body["changed_modules"] as? [String] == ["Holder"])
        #expect(try Self.run(output.path, []).output == "3\n")

        // A field inserted before `b` moves it. Reader's object has the old
        // offset, and reusing it would read `a`.
        try Self.holderClass(b: 3, inserted: true).write(to: holder)
        let layout = try build()
        #expect(Set(layout["changed_modules"] as? [String] ?? []) == ["Holder", "HolderMain", "Reader"])
        let reasons = layout["module_miss_reasons"] as? [String: Int] ?? [:]
        #expect(reasons["class structure/metadata changed"] == 1)
        #expect(reasons["dependency changed"] == 2)
        #expect(try Self.run(output.path, []).output == "3\n")

        // Each object that the index would now reuse is the one a fresh build makes.
        _ = try build(["--verify-module-index"])
        #expect(try Self.run(output.path, []).output == "3\n")

        // Undoing an edit must not bring back the object made before a layout
        // change: edit Reader, move `b` back, then restore Reader.
        let reader = classes.appendingPathComponent("Reader.class")
        try Self.readerClass(plusZero: true).write(to: reader)
        _ = try build()
        try Self.holderClass(b: 3, inserted: false).write(to: holder)
        _ = try build()
        try Self.readerClass().write(to: reader)
        let undone = try build()
        // The object of the first build is right again, as Holder has the
        // layout that it had then.
        #expect(!(undone["changed_modules"] as? [String] ?? []).contains("Reader"))
        #expect(try Self.run(output.path, []).output == "3\n")
        let verified = try build(["--verify-module-index"])
        #expect(verified["modules_regenerated"] as? Int == 3)
        #expect(try Self.run(output.path, []).output == "3\n")
    }

    @Test("Reachability summaries verify, reuse across body edits, and miss safely")
    func reachabilitySummaries() throws {
        let spacebound = try Self.spacebound()
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-reach-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let classes = dir.appendingPathComponent("classes")
        try FileManager.default.createDirectory(at: classes, withIntermediateDirectories: true)
        let cache = dir.appendingPathComponent("cache")
        let output = dir.appendingPathComponent("app")
        let statsURL = dir.appendingPathComponent("stats.json")

        // The kept results of whole searches, which a body edit takes in place
        // of the summaries. Most builds here go without, to use those.
        let snapshots = cache.appendingPathComponent("reachability").appendingPathComponent("snapshots")

        func build(verify: Bool = true, keepingResults: Bool = false) throws -> [String: Any] {
            if !keepingResults { try? FileManager.default.removeItem(at: snapshots) }
            if FileManager.default.fileExists(atPath: statsURL.path) {
                try FileManager.default.removeItem(at: statsURL)
            }
            var args = [
                "build", "--dev", "--no-default-jdk", "--main-class", "Caller",
                "-o", output.path, "--cache-dir", cache.path,
                "--stats-json", statsURL.path,
            ]
            if verify { args.append("--verify-reachability") }
            args.append(classes.path)
            let result = try Self.run(spacebound.path, args)
            #expect(result.status == 0, "\(result.output)")
            return try JSONSerialization.jsonObject(with: Data(contentsOf: statsURL)) as! [String: Any]
        }

        try Self.callerClass().write(to: classes.appendingPathComponent("Caller.class"))
        try Self.helperClass(returnValue: 7, extraMethod: false)
            .write(to: classes.appendingPathComponent("Helper.class"))
        let first = try build()
        #expect((first["reachability_summary_recorded"] as? Int ?? 0) > 0)
        #expect(try Self.run(output.path, []).output == "7\n")

        // A body edit re-resolves only the edited class's methods; callers
        // keep their reachability summaries and verification passes.
        try Self.helperClass(returnValue: 8, extraMethod: false)
            .write(to: classes.appendingPathComponent("Helper.class"))
        let edited = try build()
        #expect((edited["reachability_summary_hits"] as? Int ?? 0) > 0)
        #expect((edited["reachability_summary_misses"] as? Int ?? 0) > 0)
        #expect((edited["reachability_verified_passes"] as? Int ?? 0) > 0)
        #expect((edited["reachability_summary_delta_writes"] as? Int ?? 0) > 0)
        #expect((edited["reachability_summary_full_writes"] as? Int ?? 0) == 0)
        #expect(try Self.run(output.path, []).output == "8\n")

        // With the result of that build, another edit of a body needs none.
        try Self.helperClass(returnValue: 11, extraMethod: false)
            .write(to: classes.appendingPathComponent("Helper.class"))
        let reused = try build(keepingResults: true)
        #expect((reused["reachability_delta_calls_reused"] as? Int ?? 0) > 0)
        #expect((reused["reachability_delta_fallbacks"] as? Int ?? -1) == 0)
        #expect((reused["reachability_summary_hits"] as? Int ?? -1) == 0)
        #expect((reused["reachability_summary_misses"] as? Int ?? -1) == 0)
        #expect((reused["reachability_verified_passes"] as? Int ?? 0) > 0)
        #expect(try Self.run(output.path, []).output == "11\n")

        // A damaged result is not taken, and the build replaces it.
        for name in try FileManager.default.contentsOfDirectory(atPath: snapshots.path) {
            try "corrupt\n".write(
                to: snapshots.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        try Self.helperClass(returnValue: 12, extraMethod: false)
            .write(to: classes.appendingPathComponent("Helper.class"))
        let damaged = try build(keepingResults: true)
        #expect((damaged["reachability_delta_calls_reused"] as? Int ?? -1) == 0)
        #expect(try Self.run(output.path, []).output == "12\n")
        let replaced = try build(keepingResults: true)
        #expect((replaced["reachability_delta_calls_reused"] as? Int ?? 0) > 0)

        // A structural edit changes the shape context, so every summary is a miss.
        try Self.helperClass(returnValue: 8, extraMethod: true)
            .write(to: classes.appendingPathComponent("Helper.class"))
        let structural = try build()
        #expect((structural["reachability_summary_hits"] as? Int ?? 0) == 0)
        #expect((structural["reachability_summary_recorded"] as? Int ?? 0) > 0)
        #expect(try Self.run(output.path, []).output == "8\n")

        // A damaged summary file is a safe miss and is replaced by the build.
        let summaryDir = cache.appendingPathComponent("reachability").appendingPathComponent("summaries")
        let files = (FileManager.default.enumerator(atPath: summaryDir.path)?
            .compactMap { $0 as? String } ?? []).filter { $0.hasSuffix(".bin") || $0.hasSuffix(".fmt") }
        #expect(!files.isEmpty)
        for name in files {
            try "corrupt\n".write(
                to: summaryDir.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        try Self.helperClass(returnValue: 9, extraMethod: true)
            .write(to: classes.appendingPathComponent("Helper.class"))
        let recovered = try build()
        #expect((recovered["reachability_summary_loaded"] as? Int ?? 0) == 0)
        #expect((recovered["reachability_summary_misses"] as? Int ?? 0) > 0)
        #expect(try Self.run(output.path, []).output == "9\n")

        // Editing the same class again reuses the freshly written summaries.
        try Self.helperClass(returnValue: 10, extraMethod: true)
            .write(to: classes.appendingPathComponent("Helper.class"))
        let again = try build()
        #expect((again["reachability_summary_hits"] as? Int ?? 0) > 0)
        #expect(try Self.run(output.path, []).output == "10\n")
    }

    @Test("Profile flags, precedence, stats, cache layers and failed builds")
    func commandLine() throws {
        let spacebound = try Self.spacebound()
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-profile-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let originalClasses = dir.appendingPathComponent("original")
        let editedClasses = dir.appendingPathComponent("edited")
        try FileManager.default.createDirectory(at: originalClasses, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: editedClasses, withIntermediateDirectories: true)
        try Self.divisionClass().write(to: originalClasses.appendingPathComponent("DivMin.class"))
        try Self.divisionClass(shift: 30).write(to: editedClasses.appendingPathComponent("DivMin.class"))
        let statsURL = dir.appendingPathComponent("stats.json")

        func build(
            _ flags: [String], mainClass: String = "DivMin", input: URL = originalClasses,
            output: URL, cache: URL
        ) throws -> (status: Int32, log: String, stats: [String: Any]) {
            if FileManager.default.fileExists(atPath: statsURL.path) {
                try FileManager.default.removeItem(at: statsURL)
            }
            let result = try Self.run(
                spacebound.path,
                ["build", "--no-default-jdk", "--main-class", mainClass, "-o", output.path,
                 "--cache-dir", cache.path, "--stats-json", statsURL.path] + flags + [input.path])
            let stats = (try? JSONSerialization.jsonObject(with: Data(contentsOf: statsURL)))
                as? [String: Any] ?? [:]
            return (result.status, result.output, stats)
        }
        let defaultExpected = "-2147483648\n0\n"
        let editedExpected = "-1073741824\n0\n"
        let profileCache = dir.appendingPathComponent("profile-cache")

        // Default, development and release profiles; explicit -O wins over the profile default.
        for (flags, profile, level) in [
            ([], "default", "0"), (["--dev"], "dev", "0"), (["--release"], "release", "2"),
            (["--release", "-O0"], "release", "0"), (["--dev", "-O2"], "dev", "2"),
            (["--release", "--opt-level", "0"], "release", "0"),
        ] {
            let output = dir.appendingPathComponent("app-\(profile)-\(level)")
            let built = try build(flags, output: output, cache: profileCache)
            #expect(built.status == 0, "\(flags): \(built.log)")
            #expect(built.stats["profile"] as? String == profile)
            #expect(built.stats["opt_level"] as? String == level)
            #expect(built.stats["linked"] as? Bool == true)
            #expect(try Self.run(output.path, []).output == defaultExpected)
        }
        let conflict = try build(
            ["--dev", "--release"], output: dir.appendingPathComponent("conflict"), cache: profileCache)
        #expect(conflict.status == 2)
        #expect(conflict.log.contains("cannot be combined"))

        // The Clang version and target triple are cached under their file identity.
        let buildsDir = profileCache.appendingPathComponent("builds")
        let toolchainFiles = (FileManager.default.enumerator(atPath: buildsDir.path)?
            .compactMap { $0 as? String } ?? []).filter {
                $0.hasPrefix("toolchain-") && $0.hasSuffix(".json")
            }
        #expect(!toolchainFiles.isEmpty)
        for name in toolchainFiles {
            let data = try Data(contentsOf: buildsDir.appendingPathComponent(name))
            let cached = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            #expect((cached?["clangVersion"] as? String)?.isEmpty == false)
            #expect((cached?["targetTriple"] as? String)?.isEmpty == false)
        }

        // Development skips the stack-allocation pass, and its stats say so.
        let devOutput = dir.appendingPathComponent("dev")
        let dev = try build(
            ["--dev"], output: devOutput, cache: dir.appendingPathComponent("dev-cache"))
        #expect(dev.status == 0, "\(dev.log)")
        #expect(dev.stats["stack_objects_placed"] as? Int == 0)
        #expect(dev.stats["stack_objects_methods"] as? Int == 0)
        #expect(dev.stats["backend_pipeline_enabled"] as? Bool == false)
        #expect(dev.stats["backend"] as? String == "llvm")
        #expect((dev.stats["ir_modules"] as? Int ?? 0) >= 1)
        // The units of the runtime and the launcher.
        #expect(dev.stats["clang_processes"] as? Int == (dev.stats["runtime_units"] as? Int ?? 0) + 1)
        #expect((dev.stats["backend_span_seconds"] as? Double ?? 0) > 0)
        #expect((dev.stats["seconds"] as? [String: Any])?["stack_objects"] as? Double == 0)
        #expect(try Self.run(devOutput.path, []).output == defaultExpected)

        // Body edit: one module regenerated with an explainable reason.
        let incrementalCache = dir.appendingPathComponent("incremental-cache")
        let app = dir.appendingPathComponent("incremental-app")
        let first = try build(["--dev"], output: app, cache: incrementalCache)
        #expect(first.status == 0, "\(first.log)")
        #expect(first.stats["modules_regenerated"] as? Int == 1)
        let reasons = first.stats["module_miss_reasons"] as? [String: Int] ?? [:]
        #expect(reasons["no prior cache context (first build or build inputs/options changed)"] == 1)

        let edited = try build(
            ["--dev"], input: editedClasses, output: app, cache: incrementalCache)
        #expect(edited.status == 0, "\(edited.log)")
        #expect(edited.stats["modules_regenerated"] as? Int == 1)
        #expect(edited.stats["modules_reused"] as? Int == 0)
        let editReasons = edited.stats["module_miss_reasons"] as? [String: Int] ?? [:]
        #expect(editReasons["method body changed"] == 1)
        #expect(try Self.run(app.path, []).output == editedExpected)

        // Restoring the original bytes reuses the earlier object, not a rebuild.
        let restored = try build(["--dev"], output: app, cache: incrementalCache)
        #expect(restored.status == 0, "\(restored.log)")
        #expect(restored.stats["modules_regenerated"] as? Int == 0)
        #expect(restored.stats["modules_reused"] as? Int == 1)
        #expect(try Self.run(app.path, []).output == defaultExpected)

        // Unchanged build: whole build record hit, coherent layer stats.
        let unchanged = try build(["--dev"], output: app, cache: incrementalCache)
        #expect(unchanged.status == 0, "\(unchanged.log)")
        #expect(unchanged.stats["up_to_date"] as? Bool == true)
        #expect(unchanged.stats["modules_regenerated"] as? Int == 0)
        #expect(unchanged.stats["modules_reused"] as? Int == 1)
        let layers = unchanged.stats["cache_layers"] as? [String: Any]
        #expect((layers?["build_record"] as? [String: Any])?["hit"] as? Bool == true)
        #expect(((layers?["module_index"] as? [String: Any])?["skipped"] as? Bool) == true)
        #expect(((layers?["object"] as? [String: Any])?["skipped"] as? Bool) == true)
        #expect((unchanged.stats["seconds"] as? [String: Any])?["stack_objects"] as? Double == 0)

        // A corrupt module index is a safe, explained cache miss.
        let indexDir = incrementalCache.appendingPathComponent("module-index")
        let indexFiles = (FileManager.default.enumerator(atPath: indexDir.path)?
            .compactMap { $0 as? String } ?? []).filter { $0.hasSuffix(".shard") }
        #expect(!indexFiles.isEmpty)
        for name in indexFiles {
            try "corrupt\n".write(
                to: indexDir.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let recoveredOutput = dir.appendingPathComponent("recovered-app")
        let recovered = try build(
            ["--dev"], output: recoveredOutput, cache: incrementalCache)
        #expect(recovered.status == 0, "\(recovered.log)")
        #expect(recovered.stats["modules_regenerated"] as? Int == 1)
        let recoveredReasons = recovered.stats["module_miss_reasons"] as? [String: Int] ?? [:]
        #expect(recoveredReasons["cache index unreadable or corrupt"] == 1)
        #expect(try Self.run(recoveredOutput.path, []).output == defaultExpected)

        // A failed build keeps the last successfully published output intact.
        let good = dir.appendingPathComponent("good-app")
        let keepCache = dir.appendingPathComponent("keep-cache")
        let built = try build(["--dev"], output: good, cache: keepCache)
        #expect(built.status == 0, "\(built.log)")
        let before = try Data(contentsOf: good)
        let failed = try build(
            ["--dev"], mainClass: "DoesNotExist", output: good, cache: keepCache)
        #expect(failed.status == 1)
        #expect(try Data(contentsOf: good) == before)
        #expect(try Self.run(good.path, []).output == defaultExpected)
    }

    @Test("Backend worker batching honors count, byte and pipeline overrides")
    func backendBatching() throws {
        let spacebound = try Self.spacebound()
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-backend-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let classes = dir.appendingPathComponent("classes")
        try FileManager.default.createDirectory(at: classes, withIntermediateDirectories: true)
        try Self.callerClass().write(to: classes.appendingPathComponent("Caller.class"))
        try Self.helperClass(returnValue: 7, extraMethod: false)
            .write(to: classes.appendingPathComponent("Helper.class"))

        func build(
            name: String, environment: [String: String]
        ) throws -> (output: URL, stats: [String: Any]) {
            let root = dir.appendingPathComponent(name)
            let output = root.appendingPathComponent("app")
            let statsURL = root.appendingPathComponent("stats.json")
            let result = try Self.run(
                spacebound.path,
                ["build", "--dev", "--no-default-jdk", "--main-class", "Caller",
                 "-o", output.path, "--cache-dir", root.appendingPathComponent("cache").path,
                 "--stats-json", statsURL.path, classes.path],
                environment: environment)
            #expect(result.status == 0, "\(result.output)")
            #expect(try Self.run(output.path, []).output == "7\n")
            let stats = try JSONSerialization.jsonObject(with: Data(contentsOf: statsURL)) as! [String: Any]
            return (output, stats)
        }

        // Pipelining on and off: both modules compile correctly, and no
        // Clang compiles them.
        for (name, pipeline) in [("on", true), ("off", false)] {
            let built = try build(name: name, environment: ["SPACEBOUND_BACKEND_PIPELINE": pipeline ? "1" : "0"])
            #expect(built.stats["backend_pipeline_enabled"] as? Bool == pipeline)
            #expect(built.stats["ir_modules"] as? Int == 2)
            #expect(built.stats["clang_processes"] as? Int == (built.stats["runtime_units"] as? Int ?? 0) + 1)
            #expect((built.stats["backend_span_seconds"] as? Double ?? 0) > 0)
            #expect(((built.stats["seconds"] as? [String: Any])?["pipeline_overlap"] as? Double ?? -1) >= 0)
            for key in [
                "backend_compile_sum_seconds", "llvm_parse_sum_seconds", "llvm_optimize_sum_seconds",
                "llvm_emit_sum_seconds", "line_table_sum_seconds", "cache_store_sum_seconds",
            ] {
                #expect(built.stats[key] as? Double ?? -1 >= 0, "\(key)")
            }
        }
    }
}
