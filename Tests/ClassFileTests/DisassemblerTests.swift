import Foundation
import Testing

@testable import ClassFile

/// Hand-assembled class exercising disassembler edge cases:
/// tableswitch with a negative low bound, lookupswitch, wide iinc,
/// goto_w, ldc/ldc2_w, multianewarray.
private func edgeCaseClassBytes() -> [UInt8] {
    var out: [UInt8] = []
    func u8(_ v: UInt8) { out.append(v) }
    func u16(_ v: Int) { out.append(UInt8(v >> 8)); out.append(UInt8(v & 0xFF)) }
    func u32(_ v: UInt32) {
        out.append(UInt8(v >> 24)); out.append(UInt8((v >> 16) & 0xFF))
        out.append(UInt8((v >> 8) & 0xFF)); out.append(UInt8(v & 0xFF))
    }
    func utf8(_ s: String) {
        let bytes = Array(s.utf8)
        u8(1); u16(bytes.count); out += bytes
    }

    // Header.
    u32(0xCAFE_BABE); u16(0); u16(61)
    // Pool (count 22: indices 1...21).
    u16(22)
    utf8("T")                 // 1
    u8(7); u16(1)             // 2 Class #1
    utf8("java/lang/Object")  // 3
    u8(7); u16(3)             // 4 Class #3
    utf8("Code")              // 5
    utf8("<init>")            // 6
    utf8("()V")               // 7
    u8(12); u16(6); u16(7)    // 8 NameAndType
    u8(10); u16(4); u16(8)    // 9 Methodref Object.<init>
    utf8("run")               // 10
    utf8("(I)I")              // 11
    utf8("SourceFile")        // 12
    utf8("T.java")            // 13
    utf8("hi")                // 14
    u8(8); u16(14)            // 15 String #14
    u8(5); u32(0); u32(42)    // 16 Long 42 (slots 16,17)
    utf8("[[I")               // 18
    u8(7); u16(18)            // 19 Class #18
    // (pool indices: 20,21 unused; count covers them)
    utf8("x")                 // 20
    utf8("y")                 // 21
    u16(0x0021)               // access: public super
    u16(2); u16(4)            // this, super
    u16(0)                    // interfaces
    u16(0)                    // fields
    u16(2)                    // methods

    // <init>()V
    u16(0x0001); u16(6); u16(7); u16(1)
    u16(5) // "Code"
    let initCode: [UInt8] = [0x2A, 0xB7, 0x00, 0x09, 0xB1]
    u32(UInt32(2 + 2 + 4 + initCode.count + 2 + 2))
    u16(1); u16(1); u32(UInt32(initCode.count)); out += initCode
    u16(0); u16(0)

    // run(I)I
    u16(0x0001); u16(10); u16(11); u16(1)
    u16(5) // "Code"
    var code: [UInt8] = [0x1B] // 0: iload_1
    // 1: tableswitch, pad 2, default->30, low -1, high 1, targets 10/20/25.
    code += [0xAA, 0x00, 0x00]
    for v: UInt32 in [29, 0xFFFF_FFFF, 1, 9, 19, 24] {
        code += [UInt8(v >> 24), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]
    }
    // 28: lookupswitch, pad 3, default->50, pairs (-5->40, 7->45).
    code += [0xAB, 0x00, 0x00, 0x00]
    for v: UInt32 in [22, 2, 0xFFFF_FFFB, 12, 7, 17] {
        code += [UInt8(v >> 24), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]
    }
    code += [0x84, 0x01, 0xFF] // 56: iinc 1, -1
    code += [0xC4, 0x84, 0x01, 0x2C, 0xFF, 0xFB] // 59: wide iinc 300, -5
    code += [0xC8, 0xFF, 0xFF, 0xFF, 0xDB] // 65: goto_w -37 -> 28
    code += [0x12, 0x0F] // 69: ldc #15
    code += [0x57] // 71: pop
    code += [0x03, 0xAC] // 72: iconst_0, 73: ireturn
    code += [0x14, 0x00, 0x10] // 74: ldc2_w #16
    code += [0x58] // 77: pop2
    code += [0xC5, 0x00, 0x13, 0x02] // 78: multianewarray #19, 2
    code += [0x4D] // 82: astore_2
    code += [0x03, 0xAC] // 83: iconst_0, 84: ireturn
    u32(UInt32(2 + 2 + 4 + code.count + 2 + 2))
    u16(4); u16(4); u32(UInt32(code.count)); out += code
    u16(0); u16(0)

    // Class attributes: SourceFile.
    u16(1)
    u16(12); u32(2); u16(13)
    return out
}

@Suite("Disassembler edge cases")
struct DisassemblerTests {
    @Test("Integrated: parse hand-built class and check every instruction")
    func handBuiltClass() throws {
        let parsed = try ClassFile.parse(Data(edgeCaseClassBytes()), source: "synthetic")
        #expect(parsed.thisClass == "T")
        #expect(parsed.superClass == "java/lang/Object")
        #expect(parsed.majorVersion == 61)
        let run = try #require(parsed.methods.first { $0.name == "run" })
        let code = try #require(run.code)
        let pairs = code.instructions.map { ($0.offset, $0.opcode.mnemonic) }
        #expect(pairs.map { $0.0 } == [0, 1, 28, 56, 59, 65, 70, 72, 73, 74, 75, 78, 79, 83, 84, 85])
        #expect(pairs.map { $0.1 } == [
            "iload_1", "tableswitch", "lookupswitch", "iinc", "iinc", "goto_w",
            "ldc", "pop", "iconst_0", "ireturn", "ldc2_w", "pop2",
            "multianewarray", "astore_2", "iconst_0", "ireturn",
        ])
        #expect(code.instructions[1].operand == .tableSwitch(
            defaultTarget: 30, low: -1, high: 1, targets: [10, 20, 25]))
        #expect(code.instructions[2].operand == .lookupSwitch(
            defaultTarget: 50, pairs: [(match: -5, target: 40), (match: 7, target: 45)]))
        #expect(code.instructions[3].operand == .increment(slot: 1, amount: -1))
        let wide = code.instructions[4]
        #expect(wide.wide)
        #expect(wide.length == 6)
        #expect(wide.operand == .increment(slot: 300, amount: -5))
        #expect(code.instructions[5].operand == .branch(target: 28))
        #expect(code.instructions[6].operand == .constantPool(index: 15))
        #expect(code.instructions[10].operand == .constantPool(index: 16))
        #expect(code.instructions[12].operand == .multiArray(index: 19, dimensions: 2))
        // Wide flag is only set where the prefix was present.
        #expect(!code.instructions[3].wide)
    }

    @Test("Rejects unknown opcodes with offset")
    func unknownOpcode() {
        #expect(throws: ClassFileError.self) {
            try disassemble([0xCB], source: "synthetic")
        }
        do {
            try disassemble([0xCB], source: "synthetic")
            Issue.record("should have thrown")
        } catch let error as ClassFileError {
            #expect(error.offset == 0)
            #expect(error.message.contains("unsupported opcode"))
        } catch {
            Issue.record("wrong error type: \(error)")
        }
    }

    @Test("Rejects truncated code with offset")
    func truncated() {
        #expect(throws: ClassFileError.self) {
            try disassemble([0x12], source: "synthetic")
        }
        #expect(throws: ClassFileError.self) {
            try disassemble([0xAA], source: "synthetic")
        }
    }
}
