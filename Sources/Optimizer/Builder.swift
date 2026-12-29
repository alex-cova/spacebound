import Analysis
import ClassFile

/// Why a method stays with the direct emitter.
public struct Unsupported: Error, Equatable {
    public let reason: String
}

/// The IR of a method that the verifier has analyzed, or `Unsupported`.
public func buildFunction(
    _ classFile: ClassFile, _ method: MethodInfo, analysis: MethodAnalysis
) throws -> Function {
    guard let code = method.code, !analysis.blocks.isEmpty else { throw Unsupported(reason: "no code") }
    var builder = try Builder(classFile: classFile, method: method, code: code, analysis: analysis)
    var function = try builder.build()
    simplifyPhis(&function)
    return function
}

/// The values that the locals and the operand stack hold. A long or double
/// takes one stack entry, and two locals of which the second is empty.
private struct State {
    var locals: [Value?]
    var stack: [Value] = []
}

/// A block before its code is lowered: the phis that its entry frame asks for.
private struct Join {
    var state: State
    var caught: Value?
    /// The local or, past the locals, stack depth that each phi stands for.
    var slots: [Int] = []
    var phis: [Phi] = []
}

private struct Builder {
    let classFile: ClassFile
    let code: CodeAttribute
    let analysis: MethodAnalysis
    let returnDescriptor: Character
    let parameters: [Value]
    private let initial: State
    private var joins: [Int: Join] = [:]
    private var state: State
    private var results = 0
    /// Values that are not null however control got here.
    private var nonNull: Set<Value> = []

    init(classFile: ClassFile, method: MethodInfo, code: CodeAttribute, analysis: MethodAnalysis) throws {
        self.classFile = classFile
        self.code = code
        self.analysis = analysis
        returnDescriptor = method.descriptor.last ?? "V"
        let descriptor = try parseMethodDescriptor(method.descriptor)
        var parameters: [Value] = []
        var locals = [Value?](repeating: nil, count: code.maxLocals)
        var slot = 0
        if method.accessFlags & 0x0008 == 0 {
            parameters.append(.parameter("this", .ptr))
            locals[0] = parameters[0]
            nonNull.insert(parameters[0])
            slot = 1
        }
        for (index, type) in descriptor.parameters.enumerated() {
            let value = Value.parameter("p\(index)", valueType(type))
            parameters.append(value)
            locals[slot] = value
            slot += type.isCategory2 ? 2 : 1
        }
        self.parameters = parameters
        initial = State(locals: locals)
        state = initial
    }

    mutating func build() throws -> Function {
        let reachable = analysis.blocks.filter { analysis.entryFrames[$0.start] != nil }
        for block in reachable { try declare(block.start) }
        try enter(reachable[0].start, from: .entry, with: initial)
        var blocks: [Block] = []
        let instructionRanges = blockInstructionRanges(
            blocks: analysis.blocks, instructions: code.instructions)
        for (index, block) in analysis.blocks.enumerated() {
            guard let join = joins[block.start] else { continue }
            state = join.state
            var operations: [Operation] = []
            var terminator: Terminator?
            if let range = instructionRanges[block.start] {
                for instruction in code.instructions[range] {
                    terminator = try lower(instruction, into: &operations)
                }
            }
            if terminator == nil {
                guard index + 1 < analysis.blocks.count else { throw Unsupported(reason: "falls off the end") }
                terminator = .jump(analysis.blocks[index + 1].start)
            }
            for successor in Set(terminator!.successors).sorted() {
                guard joins[successor]?.caught == nil else {
                    throw Unsupported(reason: "a handler that code runs into")
                }
                try enter(successor, from: .block(block.start), with: state)
            }
            blocks.append(Block(
                id: block.start, caught: join.caught, operations: operations, terminator: terminator!))
        }
        // Edges backward add to the phis of blocks that are done.
        for index in blocks.indices { blocks[index].phis = joins[blocks[index].id]!.phis }
        return Function(parameters: parameters, blocks: blocks)
    }

    private mutating func newResult(_ type: ValueType) -> Value {
        results += 1
        return .result(results, type)
    }

    /// A phi for everything that the verifier says the block can read.
    private mutating func declare(_ start: Int) throws {
        let frame = analysis.entryFrames[start]!
        var join = Join(state: State(locals: Array(repeating: nil, count: code.maxLocals)))
        func phi(_ slot: Int, _ type: ValueType) -> Value {
            let result = newResult(type)
            join.slots.append(slot)
            join.phis.append(Phi(result: result, incoming: []))
            return result
        }
        for (slot, local) in frame.locals.enumerated() {
            guard case .value(let type) = local else { continue }
            join.state.locals[slot] = phi(slot, valueType(type))
        }
        if code.exceptionTable.contains(where: { $0.handlerPC == start }) {
            join.caught = newResult(.ptr)
            join.state.stack = [join.caught!]
        } else {
            join.state.stack = frame.stack.enumerated().map { phi(code.maxLocals + $0, valueType($1)) }
        }
        joins[start] = join
    }

    private mutating func enter(_ start: Int, from edge: Edge, with state: State) throws {
        guard var join = joins[start] else { throw Unsupported(reason: "branch into dead code") }
        for (index, slot) in join.slots.enumerated() {
            let type = join.phis[index].result.type
            let value: Value?
            if slot < code.maxLocals {
                // The verifier lets a local through that only some paths have
                // assigned. Nothing reads it after the others.
                value = state.locals[slot] ?? (type == .ptr ? .null : .constant(0, type))
            } else {
                let depth = slot - code.maxLocals
                value = state.stack.indices.contains(depth) ? state.stack[depth] : nil
            }
            guard let value, value.type == type else { throw Unsupported(reason: "a value that an edge lacks") }
            join.phis[index].incoming.append(Incoming(value: value, from: edge))
        }
        joins[start] = join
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
        if value.type.isWide, slot + 1 < state.locals.count { state.locals[slot + 1] = nil }
        if slot > 0, state.locals[slot - 1]?.type.isWide == true { state.locals[slot - 1] = nil }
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

    private func branch(
        _ instruction: Instruction, _ predicate: Predicate, _ left: Value, _ right: Value
    ) throws -> Terminator {
        guard case .branch(let target) = instruction.operand else { throw Unsupported(reason: "operand") }
        return .branch(
            Comparison(predicate: predicate, left: left, right: right),
            then: target, else: instruction.offset + instruction.length)
    }

    /// An operation that takes `pops` values and leaves one of type `result`.
    private mutating func java(
        _ kind: OperationKind, _ instruction: Instruction, pops: Int, result: ValueType?,
        checks: Checks = [], into out: inout [Operation]
    ) throws {
        guard state.stack.count >= pops else { throw Unsupported(reason: "stack underflow") }
        let operands = Array(state.stack.suffix(pops))
        var checks = checks
        if checks.contains(.null), let receiver = operands.first, nonNull.contains(receiver) {
            checks.remove(.null)
        }
        let offset = instruction.offset
        var handlers: [Int] = []
        for handler in code.exceptionTable where handler.startPC <= offset && offset < handler.endPC {
            guard !handlers.contains(handler.handlerPC), joins[handler.handlerPC] != nil else { continue }
            handlers.append(handler.handlerPC)
            // The locals as they are now, before the operation.
            try enter(handler.handlerPC, from: .throwing(offset), with: state)
        }
        state.stack.removeLast(pops)
        let value = result.map { newResult($0) }
        if let value {
            push(value)
            if kind == .allocation || kind == .arrayAllocation || kind == .constantObject {
                nonNull.insert(value)
            }
        }
        out.append(.java(JavaOperation(
            kind: kind, offset: offset, operands: operands, result: value, checks: checks, handlers: handlers)))
    }

    private func entry(_ index: Int) throws -> ConstantPoolEntry {
        try classFile.pool.entry(at: index, source: classFile.thisClass)
    }

    private func index(of instruction: Instruction) throws -> Int {
        switch instruction.operand {
        case .constantPool(let index), .invokeInterface(let index, _), .invokeDynamic(let index),
            .multiArray(let index, _):
            return index
        default: throw Unsupported(reason: "operand")
        }
    }

    /// The descriptor of the field or method that an instruction names.
    private func descriptor(of instruction: Instruction) throws -> String {
        let named: Int
        switch try entry(index(of: instruction)) {
        case .fieldref(_, let nameAndType), .methodref(_, let nameAndType),
            .interfaceMethodref(_, let nameAndType), .invokeDynamic(_, let nameAndType):
            named = nameAndType
        default: throw Unsupported(reason: "constant")
        }
        guard case .nameAndType(_, let descriptor) = try entry(named) else {
            throw Unsupported(reason: "constant")
        }
        return try classFile.pool.utf8(at: descriptor, source: classFile.thisClass)
    }

    private mutating func call(_ instruction: Instruction, into out: inout [Operation]) throws {
        let parsed = try parseMethodDescriptor(descriptor(of: instruction))
        var pops = parsed.parameters.count
        var checks: Checks = []
        var kind = OperationKind.call
        switch instruction.opcode {
        case .invokestatic: checks = .classInit
        case .invokedynamic: kind = .dynamicCall
        default:
            pops += 1
            checks = .null
        }
        try java(kind, instruction, pops: pops, result: parsed.returns.map(valueType), checks: checks, into: &out)
    }

    private mutating func constant(_ instruction: Instruction, into out: inout [Operation]) throws {
        switch try entry(index(of: instruction)) {
        case .integer(let number): push(.constant(Int64(number), .i32))
        case .float(let number): push(.constant(Int64(number.bitPattern), .f32))
        case .long(let number): push(.constant(Int64(number), .i64))
        case .double(let number): push(.constant(Int64(bitPattern: number.bitPattern), .f64))
        default: try java(.constantObject, instruction, pops: 0, result: .ptr, into: &out)
        }
    }

    /// The stack instructions move longs and doubles as one entry.
    private mutating func shuffle(_ opcode: Opcode) throws {
        /// The values that make up the next `slots` stack slots.
        func take(_ slots: Int) throws -> [Value] {
            let first = try pop()
            if slots == 1 || first.type.isWide { return [first] }
            return [try pop(), first]
        }
        switch opcode {
        case .pop: _ = try pop()
        case .pop2: _ = try take(2)
        case .swap:
            let first = try pop()
            let second = try pop()
            push(first)
            push(second)
        default:
            let copied = try take([.dup, .dupX1, .dupX2].contains(opcode) ? 1 : 2)
            var skipped: [Value] = []
            if opcode == .dupX1 || opcode == .dup2X1 { skipped = try take(1) }
            if opcode == .dupX2 || opcode == .dup2X2 { skipped = try take(2) }
            state.stack += copied + skipped + copied
        }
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
        case .fconst0, .fconst1, .fconst2:
            let number: Float = opcode == .fconst0 ? 0 : opcode == .fconst1 ? 1 : 2
            push(.constant(Int64(number.bitPattern), .f32))
        case .dconst0, .dconst1:
            let number: Double = opcode == .dconst0 ? 0 : 1
            push(.constant(Int64(bitPattern: number.bitPattern), .f64))
        case .bipush, .sipush:
            guard case .immediate(let number) = instruction.operand else { throw Unsupported(reason: "operand") }
            push(.constant(Int64(number), .i32))
        case .ldc, .ldcW, .ldc2W: try constant(instruction, into: &out)
        case .iload, .lload, .fload, .dload, .aload:
            guard case .localSlot(let slot) = instruction.operand else { throw Unsupported(reason: "operand") }
            try load(slot)
        case .istore, .lstore, .fstore, .dstore, .astore:
            guard case .localSlot(let slot) = instruction.operand else { throw Unsupported(reason: "operand") }
            try store(slot)
        case .iload0, .iload1, .iload2, .iload3: try load(Int(opcode.rawValue - Opcode.iload0.rawValue))
        case .lload0, .lload1, .lload2, .lload3: try load(Int(opcode.rawValue - Opcode.lload0.rawValue))
        case .fload0, .fload1, .fload2, .fload3: try load(Int(opcode.rawValue - Opcode.fload0.rawValue))
        case .dload0, .dload1, .dload2, .dload3: try load(Int(opcode.rawValue - Opcode.dload0.rawValue))
        case .aload0, .aload1, .aload2, .aload3: try load(Int(opcode.rawValue - Opcode.aload0.rawValue))
        case .istore0, .istore1, .istore2, .istore3: try store(Int(opcode.rawValue - Opcode.istore0.rawValue))
        case .lstore0, .lstore1, .lstore2, .lstore3: try store(Int(opcode.rawValue - Opcode.lstore0.rawValue))
        case .fstore0, .fstore1, .fstore2, .fstore3: try store(Int(opcode.rawValue - Opcode.fstore0.rawValue))
        case .dstore0, .dstore1, .dstore2, .dstore3: try store(Int(opcode.rawValue - Opcode.dstore0.rawValue))
        case .astore0, .astore1, .astore2, .astore3: try store(Int(opcode.rawValue - Opcode.astore0.rawValue))
        case .iinc:
            guard case .increment(let slot, let amount) = instruction.operand else {
                throw Unsupported(reason: "operand")
            }
            try load(slot)
            push(.constant(Int64(amount), .i32))
            try arithmetic(.add, into: &out)
            try store(slot)
        case .pop, .pop2, .dup, .dupX1, .dupX2, .dup2, .dup2X1, .dup2X2, .swap: try shuffle(opcode)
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
        case .idiv, .irem: try java(.division, instruction, pops: 2, result: .i32, into: &out)
        case .ldiv, .lrem: try java(.division, instruction, pops: 2, result: .i64, into: &out)
        case .fadd, .fsub, .fmul, .fdiv, .frem:
            try java(.floatingPoint, instruction, pops: 2, result: .f32, into: &out)
        case .dadd, .dsub, .dmul, .ddiv, .drem:
            try java(.floatingPoint, instruction, pops: 2, result: .f64, into: &out)
        case .fneg, .i2f, .l2f, .d2f: try java(.floatingPoint, instruction, pops: 1, result: .f32, into: &out)
        case .dneg, .i2d, .l2d, .f2d: try java(.floatingPoint, instruction, pops: 1, result: .f64, into: &out)
        case .f2i, .d2i: try java(.floatingPoint, instruction, pops: 1, result: .i32, into: &out)
        case .f2l, .d2l: try java(.floatingPoint, instruction, pops: 1, result: .i64, into: &out)
        case .fcmpl, .fcmpg, .dcmpl, .dcmpg:
            try java(.floatingPoint, instruction, pops: 2, result: .i32, into: &out)
        case .getstatic, .getfield:
            let type = valueType(try parseFieldDescriptor(descriptor(of: instruction)))
            if opcode == .getstatic {
                try java(.staticRead, instruction, pops: 0, result: type, checks: .classInit, into: &out)
            } else {
                try java(.fieldRead, instruction, pops: 1, result: type, checks: .null, into: &out)
            }
        case .putstatic:
            try java(.staticWrite, instruction, pops: 1, result: nil, checks: .classInit, into: &out)
        case .putfield: try java(.fieldWrite, instruction, pops: 2, result: nil, checks: .null, into: &out)
        case .invokevirtual, .invokespecial, .invokestatic, .invokeinterface, .invokedynamic:
            try call(instruction, into: &out)
        case .new_:
            // `String.<init>` rewrites the locals and the stack of the emitter.
            if case .class(let name) = try entry(index(of: instruction)),
                try classFile.pool.utf8(at: name, source: classFile.thisClass) == "java/lang/String"
            {
                throw Unsupported(reason: "new String")
            }
            try java(.allocation, instruction, pops: 0, result: .ptr, checks: .classInit, into: &out)
        case .newarray, .anewarray: try java(.arrayAllocation, instruction, pops: 1, result: .ptr, into: &out)
        case .multianewarray:
            guard case .multiArray(_, let dimensions) = instruction.operand else {
                throw Unsupported(reason: "operand")
            }
            try java(.arrayAllocation, instruction, pops: dimensions, result: .ptr, into: &out)
        case .arraylength:
            try java(.arrayLength, instruction, pops: 1, result: .i32, checks: .null, into: &out)
        case .iaload, .baload, .caload, .saload:
            try java(.arrayRead, instruction, pops: 2, result: .i32, checks: .null, into: &out)
        case .laload: try java(.arrayRead, instruction, pops: 2, result: .i64, checks: .null, into: &out)
        case .faload: try java(.arrayRead, instruction, pops: 2, result: .f32, checks: .null, into: &out)
        case .daload: try java(.arrayRead, instruction, pops: 2, result: .f64, checks: .null, into: &out)
        case .aaload: try java(.arrayRead, instruction, pops: 2, result: .ptr, checks: .null, into: &out)
        case .iastore, .lastore, .fastore, .dastore, .aastore, .bastore, .castore, .sastore:
            try java(.arrayWrite, instruction, pops: 3, result: nil, checks: .null, into: &out)
        case .checkcast: try java(.typeCheck, instruction, pops: 1, result: .ptr, into: &out)
        case .instanceof: try java(.typeCheck, instruction, pops: 1, result: .i32, into: &out)
        case .monitorenter: try java(.monitorEnter, instruction, pops: 1, result: nil, checks: .null, into: &out)
        case .monitorexit: try java(.monitorExit, instruction, pops: 1, result: nil, into: &out)
        case .athrow:
            try java(.throw, instruction, pops: 1, result: nil, checks: .null, into: &out)
            return .thrown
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
        case .goto_, .gotoW:
            guard case .branch(let target) = instruction.operand else { throw Unsupported(reason: "operand") }
            return .jump(target)
        case .tableswitch:
            guard case .tableSwitch(let otherwise, let low, _, let targets) = instruction.operand else {
                throw Unsupported(reason: "operand")
            }
            let cases = targets.enumerated().map {
                SwitchCase(match: Int32(truncatingIfNeeded: Int(low) + $0.offset), target: $0.element)
            }
            return .select(try pop(), cases: cases, otherwise: otherwise)
        case .lookupswitch:
            guard case .lookupSwitch(let otherwise, let pairs) = instruction.operand else {
                throw Unsupported(reason: "operand")
            }
            let cases = pairs.map { SwitchCase(match: Int32(truncatingIfNeeded: $0.match), target: $0.target) }
            return .select(try pop(), cases: cases, otherwise: otherwise)
        case .ireturn: return .return(narrow(try pop(), to: returnDescriptor, into: &out))
        case .lreturn, .freturn, .dreturn, .areturn: return .return(try pop())
        case .return_: return .return(nil)
        case .jsr, .jsrW, .ret, .wide: throw Unsupported(reason: "\(opcode)")
        }
        return nil
    }
}

private func valueType(_ type: JvmType) -> ValueType {
    switch type {
    case .int: .i32
    case .long: .i64
    case .float: .f32
    case .double: .f64
    case .null, .object, .array: .ptr
    }
}
