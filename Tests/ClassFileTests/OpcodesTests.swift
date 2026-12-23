import Testing

@testable import ClassFile

@Suite("Opcode table")
struct OpcodesTests {
    @Test("Every byte 0x00...0xC9 decodes; 0xCA...0xFF does not")
    func fullCoverage() {
        for byte in UInt8(0x00) ... UInt8(0xC9) {
            #expect(Opcode(rawValue: byte) != nil, "0x\(String(byte, radix: 16)) should decode")
        }
        for byte in UInt8(0xCA) ... UInt8(0xFF) {
            #expect(Opcode(rawValue: byte) == nil, "0x\(String(byte, radix: 16)) should not decode")
        }
    }

    @Test("Mnemonics match javap")
    func mnemonics() {
        let cases: [(UInt8, String)] = [
            (0x00, "nop"), (0x01, "aconst_null"), (0x02, "iconst_m1"),
            (0x08, "iconst_5"), (0x09, "lconst_0"), (0x0E, "dconst_0"),
            (0x10, "bipush"), (0x11, "sipush"), (0x12, "ldc"),
            (0x13, "ldc_w"), (0x14, "ldc2_w"), (0x15, "iload"),
            (0x19, "aload"), (0x1B, "iload_1"), (0x2D, "aload_3"),
            (0x32, "aaload"), (0x36, "istore"), (0x3A, "astore"),
            (0x4E, "astore_3"), (0x53, "aastore"), (0x57, "pop"),
            (0x5A, "dup_x1"), (0x5E, "dup2_x2"), (0x5F, "swap"),
            (0x60, "iadd"), (0x78, "ishl"), (0x7C, "iushr"), (0x7E, "iand"),
            (0x84, "iinc"),
            // Conversion block (regression: these were mis-numbered once).
            (0x85, "i2l"), (0x91, "i2b"), (0x94, "lcmp"), (0x98, "dcmpg"),
            // Branch block (regression: 0xA2...0xA6 were missing once).
            (0x99, "ifeq"), (0x9F, "if_icmpeq"), (0xA2, "if_icmpge"),
            (0xA3, "if_icmpgt"), (0xA4, "if_icmple"), (0xA5, "if_acmpeq"),
            (0xA6, "if_acmpne"), (0xA7, "goto"), (0xA8, "jsr"),
            (0xA9, "ret"), (0xAA, "tableswitch"), (0xAB, "lookupswitch"),
            (0xAC, "ireturn"), (0xB1, "return"), (0xB2, "getstatic"),
            (0xB6, "invokevirtual"), (0xB9, "invokeinterface"),
            (0xBA, "invokedynamic"), (0xBB, "new"), (0xBC, "newarray"),
            (0xBD, "anewarray"), (0xBE, "arraylength"), (0xBF, "athrow"),
            (0xC0, "checkcast"), (0xC1, "instanceof"), (0xC2, "monitorenter"),
            (0xC4, "wide"), (0xC5, "multianewarray"), (0xC6, "ifnull"),
            (0xC8, "goto_w"), (0xC9, "jsr_w"),
        ]
        for (byte, mnemonic) in cases {
            #expect(Opcode(rawValue: byte)?.mnemonic == mnemonic)
        }
    }
}
