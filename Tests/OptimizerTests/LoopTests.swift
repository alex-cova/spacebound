import Analysis
import ClassFile
import Foundation
import SpaceboundTestSupport
import Testing

@testable import Optimizer

private func function(_ descriptor: String, maxLocals: Int = 4, code: [UInt8]) throws -> Function {
    let data = Asm().buildData(
        thisClass: "T",
        methods: [.init(access: 0x0009, name: "m", desc: descriptor, maxStack: 4, maxLocals: maxLocals, code: code)])
    let classFile = try ClassFile.parse(data, source: "T")
    let method = classFile.methods[0]
    let analysis = try analyzeMethod(classFile, method, hierarchy: ClassHierarchy(classes: ["T": classFile]))
    return try buildFunction(classFile, method, analysis: analysis)
}

/// for (int i = 0; i < n; i += step) {} return n, with the bound and the
/// test that `bound` and `test` give.
private func countingLoop(bound: [UInt8] = [0x1A], test: UInt8 = 0xA2, step: UInt8 = 1) throws -> Function {
    return try function("(I)I", code: [0x03, 0x3C, 0x1B] + bound + [
        test, 0x00, 0x09,  // if (exit test) goto end
        0x84, 0x01, step,  // iinc 1 step
        0xA7, 0xFF, UInt8(bitPattern: Int8(-(7 + bound.count))),  // goto test
        0x1A, 0xAC,  // end: iload_0; ireturn
    ])
}

private func found(_ function: Function) -> [Loop] {
    loops(of: function, dominators: dominators(of: function))
}

@Suite("Loops")
struct LoopTests {
    @Test("A counted loop has its test as header and its increment as latch")
    func counted() throws {
        let built = try countingLoop()
        let all = found(built)
        #expect(all.count == 1)
        let loop = try #require(all.first)
        #expect(loop.header == 2)
        #expect(loop.latches == [7])
        #expect(loop.blocks == [2, 7])
        let counted = try #require(countedLoop(loop, in: built, among: all))
        #expect(counted.step == 1)
        #expect(counted.bound == .parameter("p0", .i32))
        #expect(counted.inside == 7)
        #expect(counted.outside == 13)
        #expect(counted.array == nil)
    }

    @Test("A straight method has no loop")
    func none() throws {
        let built = try function("(I)I", code: [0x1A, 0x9C, 0x00, 0x06, 0x1A, 0x74, 0xAC, 0x1A, 0xAC])
        #expect(found(built).isEmpty)
    }

    @Test("Only the inner of two nested loops is innermost")
    func nested() throws {
        let built = try function("(I)I", code: [
            0x03, 0x3C,  // 0: i = 0
            0x1B, 0x1A, 0xA2, 0x00, 0x16,  // 2: if (i >= n) goto 26
            0x03, 0x3D,  // 7: j = 0
            0x1C, 0x1A, 0xA2, 0x00, 0x09,  // 9: if (j >= n) goto 20
            0x84, 0x02, 0x01, 0xA7, 0xFF, 0xF8,  // 14: j++; goto 9
            0x84, 0x01, 0x01, 0xA7, 0xFF, 0xEB,  // 20: i++; goto 2
            0x1A, 0xAC,  // 26: return n
        ])
        let all = found(built)
        #expect(all.map(\.header) == [2, 9])
        let outer = try #require(all.first { $0.header == 2 })
        let inner = try #require(all.first { $0.header == 9 })
        #expect(outer.blocks.isSuperset(of: inner.blocks))
        #expect(!outer.isInnermost(among: all))
        #expect(inner.isInnermost(among: all))
        #expect(countedLoop(outer, in: built, among: all) == nil)
        #expect(countedLoop(inner, in: built, among: all)?.step == 1)
    }

    @Test("A test of i <= n is no counted loop: n may be MAX_VALUE")
    func inclusive() throws {
        let built = try countingLoop(test: 0xA3)  // if_icmpgt
        let all = found(built)
        #expect(all.count == 1)
        #expect(countedLoop(all[0], in: built, among: all) == nil)
    }

    @Test("A step above 1 needs a constant bound that the counter can't pass")
    func steps() throws {
        let unknown = try countingLoop(step: 2)
        #expect(countedLoop(found(unknown)[0], in: unknown, among: found(unknown)) == nil)
        let constant = try countingLoop(bound: [0x11, 0x03, 0xE8], step: 2)  // sipush 1000
        let counted = try #require(countedLoop(found(constant)[0], in: constant, among: found(constant)))
        #expect(counted.step == 2)
        #expect(counted.bound == .constant(1000, .i32))
    }

    @Test("A bound that the loop changes makes no counted loop")
    func changingBound() throws {
        // for (int i = 0; i < n; i++) n--;
        let built = try function("(I)I", code: [
            0x03, 0x3C,  // i = 0
            0x1B, 0x1A, 0xA2, 0x00, 0x0C,  // 2: if (i >= n) goto 14
            0x84, 0x01, 0x01, 0x84, 0x00, 0xFF,  // 7: i++; n--
            0xA7, 0xFF, 0xF5,  // goto 2
            0x1A, 0xAC,
        ])
        let all = found(built)
        #expect(all.count == 1)
        #expect(countedLoop(all[0], in: built, among: all) == nil)
    }
}
