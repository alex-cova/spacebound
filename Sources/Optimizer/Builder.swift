import Analysis
import ClassFile

/// Why a method stays with the direct emitter.
public struct Unsupported: Error, Equatable {
    public let reason: String
}

/// The IR of a method, or `Unsupported`. `blocks` are those of the verifier.
public func buildFunction(
    _ classFile: ClassFile, _ method: MethodInfo, blocks: [BasicBlock]
) throws -> Function {
    guard let code = method.code else { throw Unsupported(reason: "no code") }
    guard method.accessFlags & 0x0020 == 0 else { throw Unsupported(reason: "synchronized") }
    guard method.name != "<clinit>" else { throw Unsupported(reason: "class initializer") }
    guard code.exceptionTable.isEmpty else { throw Unsupported(reason: "exception handlers") }
    var builder = try Builder(classFile: classFile, method: method, code: code)
    return try builder.build(blocks)
}

/// The values that the locals and the operand stack hold. A long takes one
/// stack entry, and two locals of which the second is empty.
private struct State {
    var locals: [Value?]
    var stack: [Value] = []
}

private struct Builder {
    let classFile: ClassFile
    let code: CodeAttribute
    let returnDescriptor: Character
    var function: Function
    var state: State
    /// What each edge into a block brings along.
    private var edges: [Int: [(from: Int, state: State)]] = [:]
    private var results = 0
    private var block = 0

    init(classFile: ClassFile, method: MethodInfo, code: CodeAttribute) throws {
        self.classFile = classFile
        self.code = code
        returnDescriptor = method.descriptor.last ?? "V"
        let descriptor = try parseMethodDescriptor(method.descriptor)
        var parameters: [Value] = []
        var locals = [Value?](repeating: nil, count: code.maxLocals)
        var slot = 0
        if method.accessFlags & 0x0008 == 0 {
            parameters.append(.parameter("this", .ptr))
            locals[0] = parameters[0]
            slot = 1
        }
        for (index, type) in descriptor.parameters.enumerated() {
            let value = Value.parameter("p\(index)", try valueType(type))
            parameters.append(value)
            locals[slot] = value
            slot += type.isCategory2 ? 2 : 1
        }
        function = Function(parameters: parameters, returns: try descriptor.returns.map(valueType), blocks: [])
        state = State(locals: locals)
    }

    mutating func build(_ blocks: [BasicBlock]) throws -> Function {
        for (index, source) in blocks.enumerated() {
            block = source.start
            var phis: [Phi] = []
            if index > 0 {
                // Nothing leads here: dead code.
                guard let incoming = edges[source.start] else { continue }
                state = merge(incoming, into: &phis)
            }
            var instructions: [Operation] = []
            var terminator: Terminator?
            for instruction in code.instructions
            where instruction.offset >= source.start && instruction.offset < source.end {
                terminator = try lower(instruction, into: &instructions)
            }
            if terminator == nil {
                guard index + 1 < blocks.count else { throw Unsupported(reason: "falls off the end") }
                terminator = .jump(blocks[index + 1].start)
            }
            switch terminator! {
            case .jump(let target):
                edges[target, default: []].append((block, state))
            case .branch(_, let then, let otherwise):
                edges[then, default: []].append((block, state))
                edges[otherwise, default: []].append((block, state))
            case .return:
                break
            }
            function.blocks.append(
                Block(id: block, phis: phis, instructions: instructions, terminator: terminator!))
        }
        return function
    }

    /// Where the edges agree, their value; where they differ, a phi. A local
    /// that an edge lacks, or has with another type, is unreadable.
    private mutating func merge(_ incoming: [(from: Int, state: State)], into phis: inout [Phi]) -> State {
        func join(_ values: [Value?]) -> Value? {
            guard let first = values[0], values.allSatisfy({ $0?.type == first.type }) else { return nil }
            if values.allSatisfy({ $0 == first }) { return first }
            let result = newResult(first.type)
            phis.append(Phi(
                result: result,
                incoming: zip(values, incoming).map { Incoming(value: $0!, from: $1.from) }))
            return result
        }
        var merged = incoming[0].state
        for slot in merged.locals.indices {
            merged.locals[slot] = join(incoming.map { $0.state.locals[slot] })
        }
        // The verifier has checked that the stacks have one shape.
        for depth in merged.stack.indices {
            merged.stack[depth] = join(incoming.map { $0.state.stack[depth] })!
        }
        return merged
    }

    private mutating func newResult(_ type: ValueType) -> Value {
        results += 1
        return .result(results, type)
    }

    private mutating func pop() throws -> Value {
        guard let value = state.stack.popLast() else { throw Unsupported(reason: "stack underflow") }
        return value
    }

    private mutating func push(_ value: Value) {
        state.stack.append(value)
    }

    private mutating func load(_ slot: Int) throws {
        guard state.locals.indices.contains(slot), let value = state.locals[slot] else {
            throw Unsupported(reason: "unreadable local")
        }
        push(value)
    }

    private mutating func store(_ slot: Int) throws {
        let value = try pop()
        guard state.locals.indices.contains(slot) else { throw Unsupported(reason: "local out of bounds") }
        state.locals[slot] = value
        if value.type == .i64, slot + 1 < state.locals.count { state.locals[slot + 1] = nil }
    }

    private mutating func binary(
        _ op: BinaryOperator, _ left: Value, _ right: Value, into out: inout [Operation]
    ) -> Value {
        let result = newResult(left.type)
        out.append(.binary(op, left, right, result: result))
        return result
    }

    private mutating func convert(
        _ conversion: Conversion, _ value: Value, to type: ValueType, into out: inout [Operation]
    ) -> Value {
        let result = newResult(type)
        out.append(.convert(conversion, value, result: result))
        return result
    }

    /// Cuts an int to a boolean, byte, char or short.
    private mutating func narrow(_ value: Value, to descriptor: Character, into out: inout [Operation]) -> Value {
        switch descriptor {
        case "Z": return binary(.and, value, .constant(1, .i32), into: &out)
        case "C": return binary(.and, value, .constant(65535, .i32), into: &out)
        case "B", "S":
            let bits = Value.constant(descriptor == "B" ? 24 : 16, .i32)
            let shifted = binary(.shl, value, bits, into: &out)
            return binary(.ashr, shifted, bits, into: &out)
        default: return value
        }
    }

    private mutating func arithmetic(_ op: BinaryOperator, into out: inout [Operation]) throws {
        let right = try pop()
        let left = try pop()
        push(binary(op, left, right, into: &out))
    }

    /// Java takes a shift count modulo the width; LLVM leaves it undefined.
    private mutating func shift(_ op: BinaryOperator, into out: inout [Operation]) throws {
        var count = try pop()
        let value = try pop()
        if value.type == .i64 { count = convert(.signExtend, count, to: .i64, into: &out) }
        let mask = Value.constant(value.type == .i64 ? 63 : 31, value.type)
        let masked = binary(.and, count, mask, into: &out)
        push(binary(op, value, masked, into: &out))
    }

    private func forward(_ instruction: Instruction) throws -> Int {
        guard case .branch(let target) = instruction.operand, target > instruction.offset else {
            throw Unsupported(reason: "loop")
        }
        return target
    }

    private func branch(
        _ instruction: Instruction, _ predicate: Predicate, _ left: Value, _ right: Value
    ) throws -> Terminator {
        .branch(
            Comparison(predicate: predicate, left: left, right: right),
            then: try forward(instruction), else: instruction.offset + instruction.length)
    }

    /// Lowers one instruction; returns how the block ends if it ends here.
    private mutating func lower(
        _ instruction: Instruction, into out: inout [Operation]
    ) throws -> Terminator? {
        let opcode = instruction.opcode
        switch opcode {
        case .nop: break
        case .aconstNull: push(.null)
        case .iconstM1, .iconst0, .iconst1, .iconst2, .iconst3, .iconst4, .iconst5:
            push(.constant(Int64(opcode.rawValue) - 0x03, .i32))
        case .lconst0, .lconst1:
            push(.constant(opcode == .lconst0 ? 0 : 1, .i64))
        case .bipush, .sipush:
            guard case .immediate(let number) = instruction.operand else { throw Unsupported(reason: "operand") }
            push(.constant(Int64(number), .i32))
        case .ldc, .ldcW, .ldc2W:
            guard case .constantPool(let index) = instruction.operand else { throw Unsupported(reason: "operand") }
            switch try classFile.pool.entry(at: index, source: classFile.thisClass) {
            case .integer(let number): push(.constant(Int64(number), .i32))
            case .long(let number): push(.constant(Int64(number), .i64))
            default: throw Unsupported(reason: "constant")
            }
        case .iload, .lload, .aload:
            guard case .localSlot(let slot) = instruction.operand else { throw Unsupported(reason: "operand") }
            try load(slot)
        case .istore, .lstore, .astore:
            guard case .localSlot(let slot) = instruction.operand else { throw Unsupported(reason: "operand") }
            try store(slot)
        case .iload0, .iload1, .iload2, .iload3: try load(Int(opcode.rawValue - Opcode.iload0.rawValue))
        case .lload0, .lload1, .lload2, .lload3: try load(Int(opcode.rawValue - Opcode.lload0.rawValue))
        case .aload0, .aload1, .aload2, .aload3: try load(Int(opcode.rawValue - Opcode.aload0.rawValue))
        case .istore0, .istore1, .istore2, .istore3: try store(Int(opcode.rawValue - Opcode.istore0.rawValue))
        case .lstore0, .lstore1, .lstore2, .lstore3: try store(Int(opcode.rawValue - Opcode.lstore0.rawValue))
        case .astore0, .astore1, .astore2, .astore3: try store(Int(opcode.rawValue - Opcode.astore0.rawValue))
        case .iinc:
            guard case .increment(let slot, let amount) = instruction.operand else {
                throw Unsupported(reason: "operand")
            }
            try load(slot)
            push(.constant(Int64(amount), .i32))
            try arithmetic(.add, into: &out)
            try store(slot)
        case .pop: _ = try pop()
        case .dup:
            let value = try pop()
            push(value)
            push(value)
        case .swap:
            let first = try pop()
            let second = try pop()
            push(first)
            push(second)
        case .iadd, .ladd: try arithmetic(.add, into: &out)
        case .isub, .lsub: try arithmetic(.sub, into: &out)
        case .imul, .lmul: try arithmetic(.mul, into: &out)
        case .iand, .land: try arithmetic(.and, into: &out)
        case .ior, .lor: try arithmetic(.or, into: &out)
        case .ixor, .lxor: try arithmetic(.xor, into: &out)
        case .ishl, .lshl: try shift(.shl, into: &out)
        case .ishr, .lshr: try shift(.ashr, into: &out)
        case .iushr, .lushr: try shift(.lshr, into: &out)
        case .ineg, .lneg:
            let value = try pop()
            push(binary(.sub, .constant(0, value.type), value, into: &out))
        case .i2l: push(convert(.signExtend, try pop(), to: .i64, into: &out))
        case .l2i: push(convert(.truncate, try pop(), to: .i32, into: &out))
        case .i2b: push(narrow(try pop(), to: "B", into: &out))
        case .i2c: push(narrow(try pop(), to: "C", into: &out))
        case .i2s: push(narrow(try pop(), to: "S", into: &out))
        case .lcmp:
            let right = try pop()
            let left = try pop()
            let result = newResult(.i32)
            out.append(.compareLong(left, right, result: result))
            push(result)
        case .ifeq, .ifne, .iflt, .ifge, .ifgt, .ifle:
            let predicates: [Predicate] = [.eq, .ne, .slt, .sge, .sgt, .sle]
            let predicate = predicates[Int(opcode.rawValue - Opcode.ifeq.rawValue)]
            return try branch(instruction, predicate, try pop(), .constant(0, .i32))
        case .ifIcmpeq, .ifIcmpne, .ifIcmplt, .ifIcmpge, .ifIcmpgt, .ifIcmple:
            let predicates: [Predicate] = [.eq, .ne, .slt, .sge, .sgt, .sle]
            let right = try pop()
            let left = try pop()
            return try branch(instruction, predicates[Int(opcode.rawValue - Opcode.ifIcmpeq.rawValue)], left, right)
        case .ifAcmpeq, .ifAcmpne:
            let right = try pop()
            let left = try pop()
            return try branch(instruction, opcode == .ifAcmpeq ? .eq : .ne, left, right)
        case .ifnull, .ifnonnull:
            return try branch(instruction, opcode == .ifnull ? .eq : .ne, try pop(), .null)
        case .goto_, .gotoW: return .jump(try forward(instruction))
        case .ireturn: return .return(narrow(try pop(), to: returnDescriptor, into: &out))
        case .lreturn, .areturn: return .return(try pop())
        case .return_: return .return(nil)
        default: throw Unsupported(reason: "\(opcode)")
        }
        return nil
    }
}

private func valueType(_ type: JvmType) throws -> ValueType {
    switch type {
    case .int: .i32
    case .long: .i64
    case .float, .double: throw Unsupported(reason: "floating point")
    case .null, .object, .array: .ptr
    }
}
