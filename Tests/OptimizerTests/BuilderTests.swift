import Analysis
import ClassFile
import Foundation
import SpaceboundTestSupport
import Testing

@testable import Optimizer

private func function(
    _ descriptor: String, maxStack: Int = 4, maxLocals: Int = 4, code: [UInt8]
) throws -> Function {
    let data = Asm().buildData(
        thisClass: "T",
        methods: [.init(
            access: 0x0009, name: "m", desc: descriptor, maxStack: maxStack, maxLocals: maxLocals, code: code)])
    let classFile = try ClassFile.parse(data, source: "T")
    let method = classFile.methods[0]
    let analysis = try analyzeMethod(classFile, method, hierarchy: ClassHierarchy(classes: ["T": classFile]))
    return try buildFunction(classFile, method, blocks: analysis.blocks)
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
        #expect(join.phis[0].incoming.map(\.from) == [4, 9])
        #expect(emitLLVM(built, symbol: "m").contains("phi i32 [ %v1, %L4 ], [ %p0, %L9 ]"))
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

    @Test("Loops and calls stay with the direct emitter")
    func fallback() {
        #expect(throws: Unsupported(reason: "loop")) {
            try function("()V", code: [0xA7, 0x00, 0x00])
        }
        #expect(throws: Unsupported(reason: "idiv")) {
            try function("(II)I", code: [0x1A, 0x1B, 0x6C, 0xAC])
        }
    }
}
