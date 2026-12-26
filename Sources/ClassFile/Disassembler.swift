import Foundation

/// Decoded operand. Branch and switch targets are absolute bytecode offsets.
public enum InstructionOperand: Sendable {
    case none
    case localSlot(Int)
    case constantPool(index: Int)
    case immediate(Int)
    case increment(slot: Int, amount: Int)
    case branch(target: Int)
    case invokeInterface(index: Int, count: Int)
    case invokeDynamic(index: Int)
    case arrayElement(type: ArrayElementType)
    case multiArray(index: Int, dimensions: Int)
    case tableSwitch(defaultTarget: Int, low: Int, high: Int, targets: [Int])
    case lookupSwitch(defaultTarget: Int, pairs: [(match: Int, target: Int)])
}

public enum ArrayElementType: Int, Sendable {
    case boolean = 4
    case char = 5
    case float = 6
    case double = 7
    case byte = 8
    case short = 9
    case int = 10
    case long = 11

    public var mnemonic: String {
        switch self {
        case .boolean: return "boolean"
        case .char: return "char"
        case .float: return "float"
        case .double: return "double"
        case .byte: return "byte"
        case .short: return "short"
        case .int: return "int"
        case .long: return "long"
        }
    }
}

extension InstructionOperand: Equatable {
    public static func == (lhs: InstructionOperand, rhs: InstructionOperand) -> Bool {
        switch (lhs, rhs) {
        case (.none, .none): return true
        case (.localSlot(let a), .localSlot(let b)): return a == b
        case (.constantPool(let a), .constantPool(let b)): return a == b
        case (.immediate(let a), .immediate(let b)): return a == b
        case (.increment(let a, let b), .increment(let c, let d)): return a == c && b == d
        case (.branch(let a), .branch(let b)): return a == b
        case (.invokeInterface(let a, let b), .invokeInterface(let c, let d)): return a == c && b == d
        case (.invokeDynamic(let a), .invokeDynamic(let b)): return a == b
        case (.arrayElement(let a), .arrayElement(let b)): return a == b
        case (.multiArray(let a, let b), .multiArray(let c, let d)): return a == c && b == d
        case (.tableSwitch(let a, let b, let c, let d), .tableSwitch(let e, let f, let g, let h)):
            return a == e && b == f && c == g && d == h
        case (.lookupSwitch(let a, let b), .lookupSwitch(let c, let d)):
            return a == c && b.count == d.count
                && zip(b, d).allSatisfy { $0.match == $1.match && $0.target == $1.target }
        default: return false
        }
    }
}

/// One decoded instruction: bytecode offset, opcode, operand, total length.
public struct Instruction: Sendable {
    public let offset: Int
    public let opcode: Opcode
    public let operand: InstructionOperand
    /// When true the `wide` prefix (0xC4) widened this instruction.
    public let wide: Bool
    public let length: Int

    public init(offset: Int, opcode: Opcode, operand: InstructionOperand, wide: Bool, length: Int) {
        self.offset = offset
        self.opcode = opcode
        self.operand = operand
        self.wide = wide
        self.length = length
    }
}

/// Decode raw `Code` bytes. Throws `ClassFileError` naming the offending
/// offset for truncated code or unknown opcodes.
public func disassemble(_ code: [UInt8], source: String) throws -> [Instruction] {
    var out: [Instruction] = []
    var pos = 0

    func fail(_ message: String, at offset: Int) -> ClassFileError {
        ClassFileError(source: source, offset: offset, message: message)
    }

    func need(_ n: Int, at offset: Int) throws {
        if pos + n > code.count {
            throw fail("truncated \(out.last?.opcode.mnemonic ?? "code") (need \(n) bytes, have \(code.count - pos))", at: offset)
        }
    }

    func u8() -> UInt8 {
        defer { pos += 1 }
        return code[pos]
    }

    func u16() -> Int {
        defer { pos += 2 }
        return (Int(code[pos]) << 8) | Int(code[pos + 1])
    }

    func i16() -> Int {
        let v = u16()
        return v >= 0x8000 ? v - 0x10000 : v
    }

    func i32() -> Int {
        defer { pos += 4 }
        let v = (UInt32(code[pos]) << 24) | (UInt32(code[pos + 1]) << 16) | (UInt32(code[pos + 2]) << 8) | UInt32(code[pos + 3])
        return Int(Int32(bitPattern: v))
    }

    while pos < code.count {
        let start = pos
        guard let opcode = Opcode(rawValue: code[pos]) else {
            throw fail("unsupported opcode 0x\(String(code[pos], radix: 16))", at: start)
        }
        pos += 1
        let operand: InstructionOperand
        var wide = false

        switch opcode {
        case .bipush:
            try need(1, at: start)
            let v = Int(Int8(bitPattern: u8()))
            operand = .immediate(v)
        case .sipush:
            try need(2, at: start)
            operand = .immediate(i16())
        case .ldc:
            try need(1, at: start)
            operand = .constantPool(index: Int(u8()))
        case .ldcW, .ldc2W,
            .getstatic, .putstatic, .getfield, .putfield,
            .invokevirtual, .invokespecial, .invokestatic,
            .new_, .anewarray, .checkcast, .instanceof:
            try need(2, at: start)
            operand = .constantPool(index: u16())
        case .iload, .lload, .fload, .dload, .aload,
            .istore, .lstore, .fstore, .dstore, .astore, .ret:
            try need(1, at: start)
            operand = .localSlot(Int(u8()))
        case .iinc:
            try need(2, at: start)
            let slot = Int(u8())
            let amount = Int(Int8(bitPattern: u8()))
            operand = .increment(slot: slot, amount: amount)
        case .ifeq, .ifne, .iflt, .ifge, .ifgt, .ifle,
            .ifIcmpeq, .ifIcmpne, .ifIcmplt, .ifIcmpge, .ifIcmpgt, .ifIcmple,
            .ifAcmpeq, .ifAcmpne, .goto_, .jsr, .ifnull, .ifnonnull:
            try need(2, at: start)
            operand = .branch(target: start + i16())
        case .gotoW, .jsrW:
            try need(4, at: start)
            operand = .branch(target: start + i32())
        case .newarray:
            try need(1, at: start)
            let t = Int(u8())
            guard let element = ArrayElementType(rawValue: t) else {
                throw fail("bad newarray atype \(t)", at: start)
            }
            operand = .arrayElement(type: element)
        case .invokeinterface:
            try need(4, at: start)
            let index = u16()
            let count = Int(u8())
            let zero = u8()
            guard zero == 0 else {
                throw fail("invokeinterface fourth operand byte must be 0, got \(zero)", at: start)
            }
            operand = .invokeInterface(index: index, count: count)
        case .invokedynamic:
            try need(4, at: start)
            let index = u16()
            let z1 = u8(), z2 = u8()
            guard z1 == 0 && z2 == 0 else {
                throw fail("invokedynamic trailing bytes must be 0", at: start)
            }
            operand = .invokeDynamic(index: index)
        case .multianewarray:
            try need(3, at: start)
            operand = .multiArray(index: u16(), dimensions: Int(u8()))
        case .tableswitch:
            let pad = (4 - ((start + 1) % 4)) % 4
            try need(pad + 12, at: start)
            pos += pad
            let defaultTarget = start + i32()
            let low = i32()
            let high = i32()
            let jumpCount = high - low + 1
            guard jumpCount >= 0 && jumpCount <= code.count else {
                throw fail("tableswitch range \(low)...\(high) out of bounds", at: start)
            }
            try need(jumpCount * 4, at: start)
            operand = .tableSwitch(
                defaultTarget: defaultTarget, low: low, high: high,
                targets: (0 ..< jumpCount).map { _ in start + i32() })
        case .lookupswitch:
            let pad = (4 - ((start + 1) % 4)) % 4
            try need(pad + 8, at: start)
            pos += pad
            let defaultTarget = start + i32()
            let npairs = i32()
            guard npairs >= 0 && npairs <= code.count / 8 else {
                throw fail("lookupswitch npairs \(npairs) out of bounds", at: start)
            }
            try need(npairs * 8, at: start)
            operand = .lookupSwitch(
                defaultTarget: defaultTarget,
                pairs: (0 ..< npairs).map { _ in (match: i32(), target: start + i32()) })
        case .wide:
            try need(1, at: start)
            guard let inner = Opcode(rawValue: code[pos]) else {
                throw fail("unsupported opcode after wide: 0x\(String(code[pos], radix: 16))", at: start)
            }
            pos += 1
            wide = true
            switch inner {
            case .iload, .lload, .fload, .dload, .aload,
                .istore, .lstore, .fstore, .dstore, .astore, .ret:
                try need(2, at: start)
                operand = .localSlot(u16())
            case .iinc:
                try need(4, at: start)
                let slot = u16()
                let amount = i16()
                operand = .increment(slot: slot, amount: amount)
            default:
                throw fail("wide cannot modify \(inner.mnemonic)", at: start)
            }
            out.append(Instruction(
                offset: start, opcode: inner, operand: operand,
                wide: true, length: pos - start))
            continue
        default:
            operand = .none
        }

        out.append(Instruction(
            offset: start, opcode: opcode, operand: operand,
            wide: wide, length: pos - start))
    }
    return out
}
