import Analysis
import ClassFile
import Foundation
import SpaceboundTestSupport
import Testing

@testable import Optimizer

private func function(
    _ descriptor: String, maxStack: Int = 4, maxLocals: Int = 4, code: [UInt8],
    handlers: [(start: Int, end: Int, handler: Int, catch: String?)] = []
) throws -> Function {
    let data = Asm().buildData(
        thisClass: "T",
        methods: [.init(
            access: 0x0009, name: "m", desc: descriptor, maxStack: maxStack, maxLocals: maxLocals, code: code,
            handlers: handlers)])
    let classFile = try ClassFile.parse(data, source: "T")
    let method = classFile.methods[0]
    let analysis = try analyzeMethod(classFile, method, hierarchy: ClassHierarchy(classes: ["T": classFile]))
    return try buildFunction(classFile, method, analysis: analysis)
}

@Suite("Optimization IR")
struct BuilderTests {
    @Test("Where two paths bring different values there is a phi")
    func phi() throws {
        // return a < 0 ? -a : a
        let built = try function("(I)I", code: [
            0x1A, 0x9C, 0x00, 0x08,  // iload_0; ifge +8
            0x1A, 0x74,  // iload_0; ineg
            0xA7, 0x00, 0x04,  // goto +4
            0x1A,  // iload_0
            0xAC,  // ireturn
        ])
        let join = try #require(built.blocks.last)
        #expect(join.phis.count == 1)
        #expect(join.phis[0].incoming.map(\.from) == [.block(4), .block(9)])
    }

    @Test("Where the paths agree there is none")
    func noPhi() throws {
        let built = try function("(I)I", code: [
            0x1A, 0x99, 0x00, 0x04,  // iload_0; ifeq +4
            0x00,  // nop
            0x1A, 0xAC,  // iload_0; ireturn
        ])
        #expect(built.blocks.allSatisfy { $0.phis.isEmpty })
    }

    @Test("A loop has phis for what it changes, and for nothing else")
    func loop() throws {
        // for (int i = 0; i < n; i++) {} return n
        let built = try function("(I)I", code: [
            0x03, 0x3C,  // iconst_0; istore_1
            0x1B, 0x1A, 0xA2, 0x00, 0x09,  // 2: iload_1; iload_0; if_icmpge +9
            0x84, 0x01, 0x01,  // iinc 1 1
            0xA7, 0xFF, 0xF8,  // goto -8
            0x1A, 0xAC,  // iload_0; ireturn
        ])
        let header = try #require(built.blocks.first { $0.id == 2 })
        #expect(header.phis.count == 1)
        #expect(header.phis[0].incoming.map(\.from) == [.block(0), .block(7)])
    }

    @Test("A handler has the locals of the instructions that throw into it")
    func handler() throws {
        // int r = 1; try { r = 2; r = a / b; } catch (Throwable t) {} return r;
        let built = try function(
            "(II)I",
            code: [
                0x04, 0x3D,  // iconst_1; istore_2
                0x05, 0x3D,  // iconst_2; istore_2
                0x1A, 0x1B, 0x6C, 0x3D,  // iload_0; iload_1; idiv; istore_2
                0xA7, 0x00, 0x04,  // goto +4
                0x57,  // 11: pop
                0x1C, 0xAC,  // 12: iload_2; ireturn
            ],
            handlers: [(start: 2, end: 8, handler: 11, catch: nil)])
        let divide = try #require(built.blocks[0].operations.compactMap { operation in
            if case .java(let java) = operation { java } else { nil }
        }.first)
        #expect(divide.kind == .division)
        #expect(divide.handlers == [11])
        #expect(built.blocks.first { $0.id == 11 }?.caught != nil)
        // Past the handler, `r` is the quotient or the 2 from before it.
        let join = try #require(built.blocks.last)
        #expect(join.phis.count == 1)
        #expect(join.phis[0].incoming.map(\.value).contains(.constant(2, .i32)))
    }

    @Test("Constants fold, and a decided branch takes its dead code along")
    func folding() throws {
        // int a = 2 + 3; if (a != 5) a = a * 7; return a * 1
        var built = try function("()I", code: [
            0x05, 0x06, 0x60, 0x3B,  // iconst_2; iconst_3; iadd; istore_0
            0x1A, 0x08, 0x9F, 0x00, 0x08,  // 4: iload_0; iconst_5; if_icmpeq +8
            0x1A, 0x10, 0x07, 0x68, 0x3B,  // iload_0; bipush 7; imul; istore_0
            0x1A, 0x04, 0x68, 0xAC,  // 14: iload_0; iconst_1; imul; ireturn
        ])
        optimize(&built)
        #expect(built.blocks.map(\.id) == [0, 14])
        #expect(built.blocks.allSatisfy { $0.operations.isEmpty && $0.phis.isEmpty })
        #expect(built.blocks.last?.terminator == .return(.constant(5, .i32)))
    }

    @Test("Folding wraps and shifts as Java does")
    func wrapping() throws {
        // return (Integer.MIN_VALUE - 1) >>> 33
        var built = try function("()I", code: [
            0x04, 0x10, 0x1F, 0x78,  // iconst_1; bipush 31; ishl
            0x04, 0x64,  // iconst_1; isub
            0x10, 0x21, 0x7C,  // bipush 33; iushr
            0xAC,
        ])
        optimize(&built)
        #expect(built.blocks[0].terminator == .return(.constant(0x3FFF_FFFF, .i32)))
    }

    @Test("A loop's end dominates nothing, and its header dominates it")
    func dominance() throws {
        let built = try function("(I)V", code: [
            0x1A, 0x99, 0x00, 0x09,  // 0: iload_0; ifeq +9
            0x84, 0x00, 0xFF,  // 4: iinc 0 -1
            0xA7, 0xFF, 0xF9,  // goto -7
            0xB1,  // 10: return
        ])
        let found = dominators(of: built)
        #expect(found[4] == [0, 4])
        #expect(found[10] == [0, 10])
    }
}

@Suite("Summaries")
struct SummaryTests {
    private let keep = MethodRef(className: "T", name: "keep", descriptor: "")
    private let pass = MethodRef(className: "T", name: "pass", descriptor: "")

    @Test("A parameter that is returned or stored says so")
    func parameters() throws {
        // static Object m(Object a, Object b) { return b; }
        let built = try function("(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;", code: [0x2B, 0xB0])
        let summary = summarize([keep: SummaryInput(function: built)])[keep]!
        #expect(summary.returns == [1])
        #expect(summary.escapes.isEmpty)
        #expect(!summary.mayThrow && !summary.writesHeap)
    }

    @Test("A call of an unknown method may do anything with its arguments")
    func unknownCall() throws {
        var built = try function("(Ljava/lang/Object;)V", code: [0x2A, 0xBF])  // aload_0; athrow
        #expect(summarize([keep: SummaryInput(function: built)])[keep]!.escapes == [0])
        built = try function("(Ljava/lang/Object;)V", code: [0xB1])
        let call = JavaOperation(
            kind: .call, offset: 9, operands: [built.parameters[0]], result: nil, checks: [], handlers: [])
        built.blocks[0].operations = [.java(call)]
        let unknown = summarize([pass: SummaryInput(function: built)])[pass]!
        #expect(unknown.escapes == [0] && unknown.runsUnknownCode && unknown.mayThrow)
        // Of a method that is known to keep nothing, though it calls itself.
        let known = summarize([pass: SummaryInput(function: built, targets: [9: pass])])[pass]!
        #expect(known.escapes.isEmpty && !known.runsUnknownCode && known.makesCalls)
        // It can still run out of stack.
        #expect(known.mayThrow)
    }
}
