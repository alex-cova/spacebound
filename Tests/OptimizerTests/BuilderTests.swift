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
}
