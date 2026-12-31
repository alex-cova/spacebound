import BuildSupport
import Cache
import Foundation
import Testing

@testable import Driver

@Suite("LLVM in process")
struct LLVMBackendTests {
    private let module = Array("""
        define i32 @sum(i32 %a, i32 %b) {
          %r = add i32 %a, %b
          ret i32 %r
        }
        """.utf8)

    private func compiler(
        _ triple: String = "arm64-apple-macosx26.0.0", _ level: OptimizationLevel = .none
    ) throws -> LLVMCompiler {
        try LLVMCompiler(IRTarget(triple: triple, optimization: level))
    }

    @Test("Every supported target gets an object, at both levels", arguments: [
        "arm64-apple-macosx26.0.0", "x86_64-apple-macosx26.0.0", "arm64-apple-ios16.0.0-simulator",
        "aarch64-unknown-linux-gnu", "x86_64-unknown-linux-gnu",
    ])
    func targets(triple: String) throws {
        for level in OptimizationLevel.allCases {
            let object = try compiler(triple, level).compile(module, name: "M").bytes
            let magic: [UInt8] = triple.contains("apple") ? [0xCF, 0xFA, 0xED, 0xFE] : [0x7F, 0x45, 0x4C, 0x46]
            #expect(Array(object.prefix(4)) == magic)
        }
    }

    @Test("The same module gives the same bytes, also from another thread's compiler")
    func deterministic() throws {
        let expected = try compiler().compile(module, name: "M").bytes
        let objects = try parallelMap(items: Array(0 ..< 32), width: 8) { _ in
            try LLVMCompiler(IRTarget(triple: "arm64-apple-macosx26.0.0", optimization: .none))
                .compile(Array("define i32 @sum(i32 %a, i32 %b) {\n %r = add i32 %a, %b\n ret i32 %r\n}".utf8), name: "M")
                .bytes
        }
        #expect(objects.allSatisfy { $0 == expected })
    }

    @Test("An error names the module, and the compiler goes on")
    func errors() throws {
        let llvm = try compiler()
        do {
            _ = try llvm.compile(Array("define void @f() { nonsense }".utf8), name: "com.example.Broken")
            Issue.record("compiled nonsense")
        } catch {
            #expect("\(error)".contains("com.example.Broken"))
        }
        #expect(try !llvm.compile(module, name: "M").bytes.isEmpty)
    }

    @Test("An unknown target is an error")
    func unknownTarget() {
        #expect(throws: BuildError.self) { _ = try compiler("nothing-unknown-none") }
    }

    private func executor(_ directory: URL, pipeline: Bool) -> (BackendExecutor, ObjectCompiler) {
        let compiler = ObjectCompiler(
            clang: "clang", targetTriple: "arm64-apple-macosx26.0", optimization: .none, keyPrefix: ["v"], cache: nil)
        return (BackendExecutor(compiler: compiler, width: 3, pipeline: pipeline, maxQueuedBytes: 1), compiler)
    }

    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-llvm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }

    private func job(_ number: Int, _ ir: [UInt8], in directory: URL) -> ObjectCompiler.IRJob {
        ObjectCompiler.IRJob(
            digest: "d\(number)", name: "Class\(number)", ir: ir,
            output: directory.appendingPathComponent("\(number).o"))
    }

    @Test("A full queue makes the producer wait, and every module is compiled", arguments: [true, false])
    func boundedQueue(pipeline: Bool) throws {
        try withDirectory { directory in
            let (backend, _) = executor(directory, pipeline: pipeline)
            backend.start()
            for number in 0 ..< 40 { backend.submitIR(job(number, module, in: directory)) }
            let stats = try backend.wait()
            #expect(stats.irModules == 40)
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 40)
        }
    }

    @Test("The first failure in submission order is thrown, and no producer hangs")
    func failure() throws {
        try withDirectory { directory in
            let (backend, _) = executor(directory, pipeline: true)
            backend.start()
            for number in 0 ..< 40 {
                backend.submitIR(job(number, number < 2 ? Array("bad".utf8) : module, in: directory))
            }
            do {
                _ = try backend.wait()
                Issue.record("compiled nonsense")
            } catch {
                #expect("\(error)".contains("Class0") || "\(error)".contains("Class1"))
            }
        }
    }

    @Test("Aborting lets go of the queue")
    func abort() throws {
        try withDirectory { directory in
            let (backend, _) = executor(directory, pipeline: true)
            backend.start()
            for number in 0 ..< 10 { backend.submitIR(job(number, module, in: directory)) }
            backend.abort()
        }
    }

    @Test("A module with too little room for its lines is compiled again with more")
    func lineTableRoom() throws {
        try withDirectory { directory in
            let module = """
                declare void @g()
                @sb_line_rows = internal constant [1 x i8] zeroinitializer, section "__TEXT,__sb_lines", align 4
                @llvm.used = appending global [1 x ptr] [ptr @sb_line_rows], section "llvm.metadata"
                define void @f() "disable-tail-calls"="true" !dbg !4 {
                  call void @g(), !dbg !5
                  ret void
                }
                !llvm.dbg.cu = !{!0}
                !llvm.module.flags = !{!2, !3}
                !0 = distinct !DICompileUnit(language: DW_LANG_C99, file: !1, emissionKind: DebugDirectivesOnly)
                !1 = !DIFile(filename: "a", directory: "")
                !2 = !{i32 7, !"Dwarf Version", i32 4}
                !3 = !{i32 2, !"Debug Info Version", i32 3}
                !4 = distinct !DISubprogram(scope: !1, file: !1, line: 0, scopeLine: 16777216, unit: !0, spFlags: DISPFlagDefinition)
                !5 = !DILocation(line: 7, scope: !4)
                """
            let (_, compiler) = executor(directory, pipeline: true)
            var llvm: LLVMCompiler?
            let job = job(0, Array(module.utf8), in: directory)
            _ = try compiler.compileIR(job, llvm: &llvm)
            let object = [UInt8](try Data(contentsOf: job.output))
            let table = object.withUnsafeBytes { raw in
                ObjectFile(bytes: raw).section("__sb_lines").map { Array(raw[$0]) } ?? []
            }
            // Where the rows of method 0 start and its size, then the rows.
            #expect(table.count > 8)
            #expect(table.first == 8)
        }
    }
}
