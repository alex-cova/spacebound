import ClassFile

/// One local-variable slot.
public enum Slot: Hashable, Sendable {
    case unassigned
    /// Second half of a `long`/`double` in the previous slot.
    case top
    case value(JvmType)
}

/// The abstract state before one instruction: locals plus operand stack.
/// Local merges are lenient: conflicting locals degrade to `.top` instead
/// of failing, because javac reuses slots across regions whose values never
/// meet at runtime, and the JVM accepts those joins via stack-map
/// checkpoints. A `.top` read still fails loudly, and stack joins stay
/// strict, so leniency can never silently miscompile.
public struct Frame: Hashable, Sendable {
    public var locals: [Slot]
    public var stack: [JvmType]
}

public struct MethodAnalysis: Sendable {
    public let blocks: [BasicBlock]
    /// Entry frame per block, keyed by block start offset.
    public let entryFrames: [Int: Frame]
    /// Frame before each instruction, keyed by bytecode offset; empty if it
    /// was not kept, until `expanded` computes it again.
    public private(set) var frames: [Int: Frame]

    /// This analysis of `method` with `frames`. They take far more memory
    /// than the rest, so whoever holds many analyses drops them.
    public func expanded(
        _ classFile: ClassFile, _ method: MethodInfo, hierarchy: ClassHierarchy
    ) throws -> MethodAnalysis {
        guard frames.isEmpty, let code = method.code else { return self }
        let context = MethodContext(
            className: classFile.thisClass, methodName: method.name, descriptor: method.descriptor)
        let returns = try parseMethodDescriptor(method.descriptor).returns
        let ranges = blockInstructionRanges(blocks: blocks, instructions: code.instructions)
        var result = self
        result.frames.reserveCapacity(code.instructions.count)
        // The entry frames are the ones that the last look at each block saw.
        for block in blocks {
            guard var frame = entryFrames[block.start], let range = ranges[block.start] else { continue }
            for insn in code.instructions[range] {
                result.frames[insn.offset] = frame
                frame = try apply(
                    insn, to: frame, code: code, classFile: classFile, method: method,
                    returns: returns, hierarchy: hierarchy, context: context)
            }
        }
        return result
    }
}

/// Blocks that wait to be looked at, each once, first those that come first in
/// the code. A block then mostly has the frames of all those before it, so
/// that a long method needs few rounds.
struct BlockQueue {
    /// In descending order, to take the first block from the end.
    private var starts: [Int] = []

    mutating func insert(_ start: Int) {
        var low = 0
        var high = starts.count
        while low < high {
            let middle = (low + high) / 2
            if starts[middle] > start { low = middle + 1 } else { high = middle }
        }
        if low == starts.count || starts[low] != start { starts.insert(start, at: low) }
    }

    mutating func popFirst() -> Int? { starts.popLast() }
}

/// Verify one method: basic blocks plus type dataflow with join checking.
/// Throws `UnsupportedDiagnostic` naming class, method, descriptor, and
/// offset for unverifiable code and unsupported constructs (`jsr`/`ret`,
/// `ldc` of a dynamically-computed constant, unresolvable shapes).
public func analyzeMethod(
    _ classFile: ClassFile, _ method: MethodInfo, hierarchy: ClassHierarchy, keepingFrames: Bool = true
) throws -> MethodAnalysis {
    let context = MethodContext(
        className: classFile.thisClass, methodName: method.name, descriptor: method.descriptor)
    guard let code = method.code else {
        return MethodAnalysis(blocks: [], entryFrames: [:], frames: [:])
    }
    let handlerPCs = code.exceptionTable.map(\.handlerPC)
    let blocks = try buildBasicBlocks(
        code.instructions, context: context, source: classFile.thisClass, handlerPCs: handlerPCs)
    let blockByStart = Dictionary(uniqueKeysWithValues: blocks.map { ($0.start, $0) })
    let descriptor = try parseMethodDescriptor(method.descriptor)
    let returns = descriptor.returns
    let isStatic = method.accessFlags & 0x0008 != 0

    var entry: [Int: Frame] = [:]
    var pre: [Int: Frame] = [:]
    // Locals merged from covered instructions per handler entry. Absent
    // means no covered instruction has been simulated yet, so the handler
    // block has no entry frame until the first merge lands.
    var handlerLocals: [Int: [Slot]] = [:]
    var handlerType: [Int: JvmType] = [:]
    for handler in code.exceptionTable {
        let type: JvmType = handler.catchType.map { .object($0) } ?? .object("java/lang/Throwable")
        // Handlers sharing one entry point merge their exception types.
        if let existing = handlerType[handler.handlerPC] {
            handlerType[handler.handlerPC] = try hierarchy.join(
                existing, type, context: context, offset: handler.handlerPC)
        } else {
            handlerType[handler.handlerPC] = type
        }
    }

    var initial = Frame(
        locals: Array(repeating: .unassigned, count: code.maxLocals), stack: [])
    var slot = isStatic ? 0 : 1
    if !isStatic {
        guard code.maxLocals > 0 else {
            throw UnsupportedDiagnostic(context: context, offset: 0, message: "receiver overflows locals")
        }
        initial.locals[0] = .value(.object(classFile.thisClass))
    }
    for param in descriptor.parameters {
        guard slot < code.maxLocals else {
            throw UnsupportedDiagnostic(
                context: context, offset: 0, message: "parameter overflows locals")
        }
        initial.locals[slot] = .value(param)
        slot += param.isCategory2 ? 2 : 1
        if param.isCategory2, slot - 1 < code.maxLocals {
            initial.locals[slot - 1] = .top
        }
    }
    guard let first = blocks.first else {
        return MethodAnalysis(blocks: [], entryFrames: [:], frames: [:])
    }
    entry[first.start] = initial

    var worklist = BlockQueue()
    worklist.insert(first.start)
    var iterations = 0
    // Each round changes a slot of a frame, and a type has few supertypes.
    let maxIterations = 10_000 + blocks.count * (code.maxLocals + code.maxStack + 1) * 16
    // Build the ordered ranges once. Every worklist visit used to scan and
    // sort the entire instruction dictionary for the current block.
    let instructionRanges = blockInstructionRanges(blocks: blocks, instructions: code.instructions)
    let handlersByBlock = blockExceptionHandlers(blocks: blocks, handlers: code.exceptionTable)
    while let start = worklist.popFirst() {
        iterations += 1
        if iterations > maxIterations {
            throw UnsupportedDiagnostic(
                context: context, offset: start, message: "analysis did not converge")
        }
        guard let block = blockByStart[start], var frame = entry[start] else { continue }
        // A handler block always enters with the exception on the stack;
        // normal predecessors merge into the same entry separately.
        guard let range = instructionRanges[block.start] else { continue }
        let handlers = handlersByBlock.map { $0[block.start] ?? [] } ?? code.exceptionTable
        for insn in code.instructions[range] {
            let insnOffset = insn.offset
            if keepingFrames { pre[insnOffset] = frame }
            for handler in handlers where handler.startPC <= insnOffset && insnOffset < handler.endPC {
                let base = handlerLocals[handler.handlerPC] ?? Array(
                    repeating: .unassigned, count: code.maxLocals)
                // Handler entry locals merge all covered pre-frames leniently:
                // slots assigned anywhere in the try region may be dead at
                // handler entry (the JVM accepts those joins via stack-map
                // checkpoints); conflicts become `.top`, never an error.
                let merged = try mergeLocals(
                    base, frame.locals, hierarchy: hierarchy, context: context, offset: handler.handlerPC,
                    lenient: true)
                if handlerLocals[handler.handlerPC] != merged {
                    handlerLocals[handler.handlerPC] = merged
                    let handlerFrame = Frame(
                        locals: merged, stack: [handlerType[handler.handlerPC]!])
                    if try mergeEntry(
                        &entry, at: handler.handlerPC, with: handlerFrame,
                        hierarchy: hierarchy, context: context)
                    {
                        worklist.insert(handler.handlerPC)
                    }
                }
            }
            frame = try apply(
                insn, to: frame, code: code, classFile: classFile, method: method,
                returns: returns, hierarchy: hierarchy, context: context)
            if frame.stack.count > code.maxStack {
                throw UnsupportedDiagnostic(
                    context: context, offset: insn.offset,
                    message: "operand stack overflow (\(frame.stack.count) > max \(code.maxStack))")
            }
        }
        if block.fallsOffTheEnd {
            throw UnsupportedDiagnostic(
                context: context, offset: block.start, message: "control falls off the end of the code")
        }
        for successor in block.successors {
            if try mergeEntry(
                &entry, at: successor, with: frame,
                hierarchy: hierarchy, context: context)
            {
                worklist.insert(successor)
            }
        }
    }
    return MethodAnalysis(blocks: blocks, entryFrames: entry, frames: pre)
}

/// Both inputs are in bytecode order. Each instruction belongs to one
/// contiguous block, so the cursor advances at most once per instruction.
public func blockInstructionRanges(blocks: [BasicBlock], instructions: [Instruction]) -> [Int: Range<Int>] {
    var ranges: [Int: Range<Int>] = [:]
    ranges.reserveCapacity(blocks.count)
    var cursor = 0
    for block in blocks {
        while cursor < instructions.count && instructions[cursor].offset < block.start {
            cursor += 1
        }
        let first = cursor
        while cursor < instructions.count && instructions[cursor].offset < block.end {
            cursor += 1
        }
        ranges[block.start] = first..<cursor
    }
    return ranges
}

/// Filter handler coverage once per block, not once per visit/instruction.
/// Preserve original table order and exact per-instruction boundary checks.
func blockExceptionHandlers(
    blocks: [BasicBlock], handlers: [ExceptionHandler], maxCoverage: Int = 1_000_000
) -> [Int: [ExceptionHandler]]? {
    guard !handlers.isEmpty else { return [:] }
    var result: [Int: [ExceptionHandler]] = [:]
    var coverage = 0
    for handler in handlers where handler.startPC < handler.endPC {
        // The first block whose end is after the start of the protected range.
        var low = 0
        var high = blocks.count
        while low < high {
            let mid = low + (high - low) / 2
            if blocks[mid].end <= handler.startPC { low = mid + 1 } else { high = mid }
        }
        var index = low
        while index < blocks.count && blocks[index].start < handler.endPC {
            // Pathological exception tables can cover nearly every block.
            // Bound index memory and fall back to the original exact scan.
            guard coverage < maxCoverage else { return nil }
            result[blocks[index].start, default: []].append(handler)
            coverage += 1
            index += 1
        }
    }
    return result
}

private func mergeEntry(
    _ entry: inout [Int: Frame], at start: Int, with frame: Frame,
    hierarchy: ClassHierarchy, context: MethodContext
) throws -> Bool {
    if let existing = entry[start] {
        let merged = try mergeFrames(existing, frame, hierarchy: hierarchy, context: context, offset: start)
        if merged != existing {
            entry[start] = merged
            return true
        }
        return false
    }
    entry[start] = frame
    return true
}

func mergeFrames(
    _ a: Frame, _ b: Frame, hierarchy: ClassHierarchy, context: MethodContext, offset: Int
) throws -> Frame {
    guard a.stack.count == b.stack.count else {
        throw UnsupportedDiagnostic(
            context: context, offset: offset,
            message: "inconsistent stack depth at control-flow join (\(a.stack.count) vs \(b.stack.count))")
    }
    guard a.locals.count == b.locals.count else {
        throw UnsupportedDiagnostic(
            context: context, offset: offset, message: "inconsistent locals size at control-flow join")
    }
    // Locals merge leniently (see Frame docs); stack joins stay strict.
    return Frame(
        locals: try mergeLocals(
            a.locals, b.locals, hierarchy: hierarchy, context: context, offset: offset, lenient: true),
        stack: try zip(a.stack, b.stack).map {
            try hierarchy.join($0, $1, context: context, offset: offset)
        })
}

func mergeLocals(
    _ a: [Slot], _ b: [Slot], hierarchy: ClassHierarchy, context: MethodContext, offset: Int,
    lenient: Bool = false
) throws -> [Slot] {
    return try zip(a, b).map { x, y in
        switch (x, y) {
        case (.unassigned, let s), (let s, .unassigned):
            return s
        case (.top, .top), (.top, .value), (.value, .top):
            // A half-overwritten pair is corrupt under strict checking;
            // under leniency it degrades to .top (reads still fail loudly).
            if case (.top, .top) = (x, y) {
                return .top
            }
            if lenient {
                return .top
            }
            throw UnsupportedDiagnostic(
                context: context, offset: offset,
                message: "incompatible locals at control-flow join")
        case (.value(let t1), .value(let t2)):
            do {
                return .value(try hierarchy.join(t1, t2, context: context, offset: offset))
            } catch {
                if lenient {
                    return .top
                }
                throw error
            }
        }
    }
}

// MARK: - Transfer function

private func apply(
    _ insn: Instruction, to frame: Frame, code: CodeAttribute,
    classFile: ClassFile, method _: MethodInfo, returns: JvmType?,
    hierarchy: ClassHierarchy, context: MethodContext
) throws -> Frame {
    var frame = frame
    let source = classFile.thisClass
    let offset = insn.offset

    func fail(_ message: String) -> UnsupportedDiagnostic {
        UnsupportedDiagnostic(context: context, offset: offset, message: message)
    }
    func pop() throws -> JvmType {
        guard let top = frame.stack.popLast() else {
            throw fail("operand stack underflow")
        }
        return top
    }
    func push(_ type: JvmType) {
        frame.stack.append(type)
    }
    func local(_ index: Int) throws -> JvmType {
        guard index >= 0 && index < code.maxLocals else {
            throw fail("local variable index \(index) out of bounds (max \(code.maxLocals))")
        }
        switch frame.locals[index] {
        case .value(let type): return type
        case .unassigned: throw fail("use of unassigned local \(index)")
        case .top: throw fail("read of second half of long/double at local \(index)")
        }
    }
    func store(_ index: Int, _ type: JvmType) throws {
        guard index >= 0 && index < code.maxLocals else {
            throw fail("local variable index \(index) out of bounds (max \(code.maxLocals))")
        }
        if type.isCategory2 {
            guard index + 1 < code.maxLocals else {
                throw fail("long/double at local \(index) overflows locals")
            }
        }
        frame.locals[index] = .value(type)
        if type.isCategory2 {
            frame.locals[index + 1] = .top
        } else if index + 1 < code.maxLocals, frame.locals[index + 1] == .top {
            // Overwrote the second half of a long/double pair.
            frame.locals[index + 1] = .unassigned
        }
        if index > 0, case .value(let prev) = frame.locals[index - 1], prev.isCategory2 {
            // Overwrote the second half of the pair starting at index - 1.
            frame.locals[index - 1] = .unassigned
        }
    }
    func popInt() throws {
        let t = try pop()
        if t != .int { throw fail("expected int, found \(t)") }
    }
    func popReference() throws -> JvmType {
        let t = try pop()
        guard t.isReference else {
            throw fail("expected reference, found \(t)")
        }
        return t
    }
    /// An array whose elements an instruction reads or writes as `element`.
    /// The arrays of boolean, byte, char, short and int count as one kind.
    func popArray(of element: JvmType) throws {
        let t = try pop()
        switch t {
        case .array(element, dimensions: 1), .null: return
        case _ where hierarchy.isWidened(t): return
        default: throw fail("\(insn.opcode.mnemonic) on \(t)")
        }
    }
    /// A reference that can stand where `type` is expected.
    func popObject(_ type: String) throws {
        let t = try pop()
        guard t.isReference, hierarchy.isWidened(t) || hierarchy.isAssignable(from: t, to: .object(type)) else {
            throw fail("\(insn.opcode.mnemonic) needs a \(type), found \(t)")
        }
    }

    switch insn.opcode {
    case .nop:
        break
    case .aconstNull:
        push(.null)
    case .iconstM1, .iconst0, .iconst1, .iconst2, .iconst3, .iconst4, .iconst5, .bipush, .sipush:
        push(.int)
    case .lconst0, .lconst1:
        push(.long)
    case .fconst0, .fconst1, .fconst2:
        push(.float)
    case .dconst0, .dconst1:
        push(.double)
    case .ldc, .ldcW:
        guard case .constantPool(let index) = insn.operand else { throw fail("ldc without constant") }
        let entry = try poolEntry(classFile, at: index, source: source, offset: offset)
        switch entry {
        case .string: push(.object("java/lang/String"))
        case .class: push(.object("java/lang/Class"))
        case .integer: push(.int)
        case .float: push(.float)
        case .methodType: push(.object("java/lang/invoke/MethodType"))
        case .methodHandle: push(.object("java/lang/invoke/MethodHandle"))
        default: throw fail("ldc of \(entry.tagName) is not supported")
        }
    case .ldc2W:
        guard case .constantPool(let index) = insn.operand else { throw fail("ldc2_w without constant") }
        let entry = try poolEntry(classFile, at: index, source: source, offset: offset)
        switch entry {
        case .long: push(.long)
        case .double: push(.double)
        default: throw fail("ldc2_w of \(entry.tagName) is not supported")
        }
    case .iload:
        guard case .localSlot(let i) = insn.operand, try local(i) == .int else {
            throw fail("iload from non-int local")
        }
        push(.int)
    case .fload:
        guard case .localSlot(let i) = insn.operand, try local(i) == .float else {
            throw fail("fload from non-float local")
        }
        push(.float)
    case .lload:
        guard case .localSlot(let i) = insn.operand, try local(i) == .long else {
            throw fail("lload from non-long local")
        }
        push(.long)
    case .dload:
        guard case .localSlot(let i) = insn.operand, try local(i) == .double else {
            throw fail("dload from non-double local")
        }
        push(.double)
    case .aload:
        guard case .localSlot(let i) = insn.operand else { throw fail("aload without local") }
        let t = try local(i)
        guard t.isReference else {
            throw fail("aload from non-reference local \(i) (\(t))")
        }
        push(t)
    case .iload0, .iload1, .iload2, .iload3:
        let i = insn.opcode == .iload0 ? 0 : insn.opcode == .iload1 ? 1 : insn.opcode == .iload2 ? 2 : 3
        guard try local(i) == .int else { throw fail("iload from non-int local") }
        push(.int)
    case .lload0, .lload1, .lload2, .lload3:
        let i = insn.opcode == .lload0 ? 0 : insn.opcode == .lload1 ? 1 : insn.opcode == .lload2 ? 2 : 3
        guard try local(i) == .long else { throw fail("lload from non-long local") }
        push(.long)
    case .fload0, .fload1, .fload2, .fload3:
        let i = insn.opcode == .fload0 ? 0 : insn.opcode == .fload1 ? 1 : insn.opcode == .fload2 ? 2 : 3
        guard try local(i) == .float else { throw fail("fload from non-float local") }
        push(.float)
    case .dload0, .dload1, .dload2, .dload3:
        let i = insn.opcode == .dload0 ? 0 : insn.opcode == .dload1 ? 1 : insn.opcode == .dload2 ? 2 : 3
        guard try local(i) == .double else { throw fail("dload from non-double local") }
        push(.double)
    case .aload0, .aload1, .aload2, .aload3:
        let t = try local(insn.opcode == .aload0 ? 0 : insn.opcode == .aload1 ? 1 : insn.opcode == .aload2 ? 2 : 3)
        guard t.isReference else {
            throw fail("aload from non-reference local (\(t))")
        }
        push(t)
    case .iaload, .baload, .caload, .saload:
        try popInt()
        try popArray(of: .int)
        push(.int)
    case .laload:
        try popInt()
        try popArray(of: .long)
        push(.long)
    case .faload:
        try popInt()
        try popArray(of: .float)
        push(.float)
    case .daload:
        try popInt()
        try popArray(of: .double)
        push(.double)
    case .aaload:
        try popInt()
        switch try popReference() {
        case .array(let element, let dims) where dims > 1 || element.isReference:
            // Array types flatten dimensions: loading from `T[][]`
            // yields `T[]`, and from `T[]` yields `T`.
            push(dims > 1 ? .array(element, dimensions: dims - 1) : element)
        case .null: push(.null)
        case let other: throw fail("aaload from non-array (\(other))")
        }
    case .istore:
        guard case .localSlot(let i) = insn.operand else { throw fail("istore without local") }
        try popInt()
        try store(i, .int)
    case .lstore:
        guard case .localSlot(let i) = insn.operand else { throw fail("lstore without local") }
        let t = try pop()
        guard t == .long else { throw fail("lstore of non-long (\(t))") }
        try store(i, .long)
    case .fstore:
        guard case .localSlot(let i) = insn.operand else { throw fail("fstore without local") }
        let t = try pop()
        guard t == .float else { throw fail("fstore of non-float (\(t))") }
        try store(i, .float)
    case .dstore:
        guard case .localSlot(let i) = insn.operand else { throw fail("dstore without local") }
        let t = try pop()
        guard t == .double else { throw fail("dstore of non-double (\(t))") }
        try store(i, .double)
    case .astore:
        guard case .localSlot(let i) = insn.operand else { throw fail("astore without local") }
        try store(i, popReference())
    case .istore0, .istore1, .istore2, .istore3:
        try popInt()
        try store(insn.opcode == .istore0 ? 0 : insn.opcode == .istore1 ? 1 : insn.opcode == .istore2 ? 2 : 3, .int)
    case .lstore0, .lstore1, .lstore2, .lstore3:
        let t = try pop()
        guard t == .long else { throw fail("lstore of non-long (\(t))") }
        try store(insn.opcode == .lstore0 ? 0 : insn.opcode == .lstore1 ? 1 : insn.opcode == .lstore2 ? 2 : 3, .long)
    case .fstore0, .fstore1, .fstore2, .fstore3:
        let t = try pop()
        guard t == .float else { throw fail("fstore of non-float (\(t))") }
        try store(insn.opcode == .fstore0 ? 0 : insn.opcode == .fstore1 ? 1 : insn.opcode == .fstore2 ? 2 : 3, .float)
    case .dstore0, .dstore1, .dstore2, .dstore3:
        let t = try pop()
        guard t == .double else { throw fail("dstore of non-double (\(t))") }
        try store(insn.opcode == .dstore0 ? 0 : insn.opcode == .dstore1 ? 1 : insn.opcode == .dstore2 ? 2 : 3, .double)
    case .astore0, .astore1, .astore2, .astore3:
        try store(
            insn.opcode == .astore0 ? 0 : insn.opcode == .astore1 ? 1 : insn.opcode == .astore2 ? 2 : 3,
            popReference())
    case .iastore, .bastore, .castore, .sastore:
        try popInt()
        try popInt()
        try popArray(of: .int)
    case .lastore:
        let t = try pop()
        guard t == .long else { throw fail("lastore of non-long (\(t))") }
        try popInt()
        try popArray(of: .long)
    case .fastore:
        let t = try pop()
        guard t == .float else { throw fail("fastore of non-float (\(t))") }
        try popInt()
        try popArray(of: .float)
    case .dastore:
        let t = try pop()
        guard t == .double else { throw fail("dstore of non-double (\(t))") }
        try popInt()
        try popArray(of: .double)
    case .aastore:
        _ = try popReference()
        try popInt()
        switch try popReference() {
        case .array(let element, let dims) where dims > 1 || element.isReference: break
        case .null: break
        case let other where hierarchy.isWidened(other): break
        case let other: throw fail("aastore on \(other)")
        }
    case .pop:
        let t = try pop()
        if t.isCategory2 { throw fail("pop of category-2 value") }
    case .pop2:
        if let top = frame.stack.last, top.isCategory2 {
            _ = try pop()
        } else {
            let a = try pop()
            let b = try pop()
            if a.isCategory2 || b.isCategory2 {
                throw fail("pop2 across category-2 values")
            }
        }
    case .dup, .dupX1, .dupX2, .dup2, .dup2X1, .dup2X2:
        guard let copy = StackCopy(insn.opcode, stack: frame.stack) else {
            throw fail("\(insn.opcode.mnemonic) with invalid value forms")
        }
        frame.stack.insert(
            contentsOf: Array(frame.stack.suffix(copy.copied)),
            at: frame.stack.count - copy.copied - copy.skipped)
    case .swap:
        guard frame.stack.count >= 2 else { throw fail("swap underflow") }
        let a = frame.stack[frame.stack.count - 1]
        let b = frame.stack[frame.stack.count - 2]
        guard !a.isCategory2 && !b.isCategory2 else { throw fail("swap of category-2 values") }
        frame.stack[frame.stack.count - 1] = b
        frame.stack[frame.stack.count - 2] = a
    case .iadd, .isub, .imul, .idiv, .irem, .iand, .ior, .ixor, .ishl, .ishr, .iushr:
        try popInt()
        try popInt()
        push(.int)
    case .ladd, .lsub, .lmul, .ldiv, .lrem, .land, .lor, .lxor:
        let a = try pop()
        let b = try pop()
        guard a == .long && b == .long else { throw fail("expected two longs") }
        push(.long)
    case .lshl, .lshr, .lushr:
        try popInt()
        let v = try pop()
        guard v == .long else { throw fail("expected long") }
        push(.long)
    case .fadd, .fsub, .fmul, .fdiv, .frem:
        let a = try pop()
        let b = try pop()
        guard a == .float && b == .float else { throw fail("expected two floats") }
        push(.float)
    case .dadd, .dsub, .dmul, .ddiv, .drem:
        let a = try pop()
        let b = try pop()
        guard a == .double && b == .double else { throw fail("expected two doubles") }
        push(.double)
    case .ineg:
        try popInt()
        push(.int)
    case .lneg:
        let t = try pop()
        guard t == .long else { throw fail("lneg of non-long (\(t))") }
        push(.long)
    case .fneg:
        let t = try pop()
        guard t == .float else { throw fail("fneg of non-float (\(t))") }
        push(.float)
    case .dneg:
        let t = try pop()
        guard t == .double else { throw fail("dneg of non-double (\(t))") }
        push(.double)
    case .iinc:
        guard case .increment(let slot, _) = insn.operand else { throw fail("iinc without slot") }
        let t = try local(slot)
        guard t == .int else { throw fail("iinc of non-int local \(slot)") }
    case .i2l:
        try popInt()
        push(.long)
    case .i2f, .i2d:
        try popInt()
        push(insn.opcode == .i2f ? .float : .double)
    case .l2i:
        let t = try pop()
        guard t == .long else { throw fail("l2i of non-long (\(t))") }
        push(.int)
    case .l2f:
        let t = try pop()
        guard t == .long else { throw fail("l2f of non-long (\(t))") }
        push(.float)
    case .l2d:
        let t = try pop()
        guard t == .long else { throw fail("l2d of non-long (\(t))") }
        push(.double)
    case .f2i:
        let t = try pop()
        guard t == .float else { throw fail("f2i of non-float (\(t))") }
        push(.int)
    case .f2l:
        let t = try pop()
        guard t == .float else { throw fail("f2l of non-float (\(t))") }
        push(.long)
    case .f2d:
        let t = try pop()
        guard t == .float else { throw fail("f2d of non-float (\(t))") }
        push(.double)
    case .d2i:
        let t = try pop()
        guard t == .double else { throw fail("d2i of non-double (\(t))") }
        push(.int)
    case .d2l:
        let t = try pop()
        guard t == .double else { throw fail("d2l of non-double (\(t))") }
        push(.long)
    case .d2f:
        let t = try pop()
        guard t == .double else { throw fail("d2f of non-double (\(t))") }
        push(.float)
    case .i2b, .i2c, .i2s:
        try popInt()
        push(.int)
    case .lcmp:
        let a = try pop()
        let b = try pop()
        guard a == .long && b == .long else { throw fail("lcmp of non-longs") }
        push(.int)
    case .fcmpl, .fcmpg:
        let a = try pop()
        let b = try pop()
        guard a == .float && b == .float else { throw fail("fcmp of non-floats") }
        push(.int)
    case .dcmpl, .dcmpg:
        let a = try pop()
        let b = try pop()
        guard a == .double && b == .double else { throw fail("dcmp of non-doubles") }
        push(.int)
    case .ifeq, .ifne, .iflt, .ifge, .ifgt, .ifle:
        try popInt()
    case .ifIcmpeq, .ifIcmpne, .ifIcmplt, .ifIcmpge, .ifIcmpgt, .ifIcmple:
        try popInt()
        try popInt()
    case .ifAcmpeq, .ifAcmpne:
        _ = try popReference()
        _ = try popReference()
    case .ifnull, .ifnonnull:
        _ = try popReference()
    case .goto_, .gotoW, .tableswitch, .lookupswitch:
        if insn.opcode == .tableswitch || insn.opcode == .lookupswitch {
            try popInt()
        }
    case .jsr, .jsrW, .ret:
        throw fail("subroutines (\(insn.opcode.mnemonic)) are not supported")
    case .ireturn:
        let t = try pop()
        guard t == .int, returns == .int else {
            throw fail("ireturn of \(t) but method returns \(returns.map(String.init(describing:)) ?? "void")")
        }
    case .lreturn:
        let t = try pop()
        guard t == .long, returns == .long else { throw fail("lreturn mismatch") }
    case .freturn:
        let t = try pop()
        guard t == .float, returns == .float else { throw fail("freturn mismatch") }
    case .dreturn:
        let t = try pop()
        guard t == .double, returns == .double else { throw fail("dreturn mismatch") }
    case .areturn:
        let t = try pop()
        guard let ret = returns, ret.isReference else {
            throw fail("areturn of \(t) but method returns \(returns.map(String.init(describing:)) ?? "void")")
        }
        // Control-flow merges often widen to `Object`; javac already proved the
        // return is safe and codegen treats references uniformly.
        if t == .object("java/lang/Object"), case .object = ret {
            break
        }
        guard hierarchy.verifies(from: t, to: ret) else {
            throw fail("areturn of \(t) but method returns \(returns.map(String.init(describing:)) ?? "void")")
        }
    case .return_:
        guard returns == nil else {
            throw fail("bare return in method returning \(returns!)")
        }
    case .getstatic, .putstatic, .getfield, .putfield:
        guard case .constantPool(let index) = insn.operand else { throw fail("field access without constant") }
        let entry = try poolEntry(classFile, at: index, source: source, offset: offset)
        guard case .fieldref(let ownerIndex, let natIndex) = entry else {
            throw fail("\(insn.opcode.mnemonic) of non-field constant")
        }
        let owner = try classFile.pool.className(at: ownerIndex, source: source)
        let (_, descriptor) = try classFile.pool.nameAndType(at: natIndex, source: source)
        let fieldType = try fieldDescriptorType(
            descriptor, context: context, offset: offset)
        switch insn.opcode {
        case .getstatic:
            push(fieldType)
        case .putstatic:
            let v = try pop()
            guard hierarchy.verifies(from: v, to: fieldType) else {
                throw fail("putstatic of \(v) into \(fieldType)")
            }
        case .getfield:
            try popObject(owner)
            push(fieldType)
        case .putfield:
            let v = try pop()
            try popObject(owner)
            guard hierarchy.verifies(from: v, to: fieldType) else {
                throw fail("putfield of \(v) into \(fieldType)")
            }
        default:
            throw fail("internal error")
        }
    case .invokevirtual, .invokespecial, .invokestatic, .invokeinterface:
        try applyInvoke(
            insn, to: &frame, classFile: classFile, hierarchy: hierarchy,
            context: context, source: source, offset: offset, fail: fail)
    case .invokedynamic:
        guard case .invokeDynamic(let index) = insn.operand else {
            throw fail("invokedynamic without constant")
        }
        let entry = try poolEntry(classFile, at: index, source: source, offset: offset)
        guard case .invokeDynamic(_, let natIndex) = entry else {
            throw fail("invokedynamic of non-InvokeDynamic constant")
        }
        let (_, descriptor) = try classFile.pool.nameAndType(at: natIndex, source: source)
        let parsed = try methodDescriptorType(descriptor, context: context, offset: offset)
        for want in parsed.parameters.reversed() {
            let got = try pop()
            guard hierarchy.verifies(from: got, to: want) else {
                throw fail("invokedynamic argument \(got) not assignable to \(want)")
            }
        }
        if let ret = parsed.returns {
            push(ret)
        }
    case .new_:
        guard case .constantPool(let index) = insn.operand else { throw fail("new without constant") }
        let entry = try poolEntry(classFile, at: index, source: source, offset: offset)
        guard case .class(let nameIndex) = entry else { throw fail("new of non-class constant") }
        // Simplification: `new` pushes the initialized reference type.
        // Full uninitialized-object tracking (JVMS §4.10.1.9) is unnecessary
        // for reachability and codegen types.
        push(.object(try classFile.pool.utf8(at: nameIndex, source: source)))
    case .newarray:
        guard case .arrayElement(let element) = insn.operand else { throw fail("newarray without type") }
        try popInt()
        push(.array(primitiveType(element), dimensions: 1))
    case .anewarray:
        guard case .constantPool(let index) = insn.operand else { throw fail("anewarray without constant") }
        try popInt()
        let entry = try poolEntry(classFile, at: index, source: source, offset: offset)
        guard case .class(let nameIndex) = entry else { throw fail("anewarray of non-class constant") }
        let name = try classFile.pool.utf8(at: nameIndex, source: source)
        push(arrayOf(name, context: context, offset: offset))
    case .arraylength:
        let t = try pop()
        guard t == .null || isArray(t) else {
            throw fail("arraylength of non-array (\(t))")
        }
        push(.int)
    case .athrow:
        try popObject("java/lang/Throwable")
    case .checkcast:
        guard case .constantPool(let index) = insn.operand else { throw fail("checkcast without constant") }
        let t = try pop()
        guard t.isReference else {
            throw fail("checkcast of non-reference (\(t))")
        }
        let entry = try poolEntry(classFile, at: index, source: source, offset: offset)
        guard case .class(let nameIndex) = entry else { throw fail("checkcast of non-class constant") }
        let name = try classFile.pool.utf8(at: nameIndex, source: source)
        push(name.first == "[" ? (try fieldDescriptorType(name, context: context, offset: offset)) : .object(name))
    case .instanceof:
        let t = try pop()
        guard t.isReference else {
            throw fail("instanceof on non-reference (\(t))")
        }
        push(.int)
    case .monitorenter, .monitorexit:
        _ = try popReference()
    case .wide:
        throw fail("internal error: wide should have been folded by the disassembler")
    case .multianewarray:
        guard case .multiArray(let index, let dimensions) = insn.operand else {
            throw fail("multianewarray without constant")
        }
        let entry = try poolEntry(classFile, at: index, source: source, offset: offset)
        guard case .class(let nameIndex) = entry else { throw fail("multianewarray of non-class constant") }
        let name = try classFile.pool.utf8(at: nameIndex, source: source)
        let type = try fieldDescriptorType(name, context: context, offset: offset)
        guard case .array = type else {
            throw fail("multianewarray of non-array type \(name)")
        }
        for _ in 0 ..< dimensions {
            try popInt()
        }
        push(type)
    }
    return frame
}

private func isArray(_ type: JvmType) -> Bool {
    if case .array = type { return true }
    return false
}

private func primitiveType(_ element: ArrayElementType) -> JvmType {
    switch element {
    case .boolean, .char, .byte, .short, .int: return .int
    case .float: return .float
    case .double: return .double
    case .long: return .long
    }
}

private func arrayOf(_ name: String, context: MethodContext, offset: Int) -> JvmType {
    if name.first == "[", let parsed = try? parseFieldDescriptor(name) {
        if case .array(let element, let dims) = parsed {
            return .array(element, dimensions: dims + 1)
        }
        return .array(parsed, dimensions: 1)
    }
    return .array(.object(name), dimensions: 1)
}

private func poolEntry(
    _ classFile: ClassFile, at index: Int, source: String, offset: Int
) throws -> ConstantPoolEntry {
    do {
        return try classFile.pool.entry(at: index, source: source)
    } catch let error as ClassFileError {
        throw UnsupportedDiagnostic(
            context: MethodContext(
                className: classFile.thisClass, methodName: "", descriptor: ""),
            offset: offset, message: error.message)
    }
}

private func fieldDescriptorType(
    _ descriptor: String, context: MethodContext, offset: Int
) throws -> JvmType {
    do {
        return try parseFieldDescriptor(descriptor)
    } catch {
        throw UnsupportedDiagnostic(
            context: context, offset: offset,
            message: "malformed field descriptor `\(descriptor)`")
    }
}

private func methodDescriptorType(
    _ descriptor: String, context: MethodContext, offset: Int
) throws -> ParsedMethodDescriptor {
    do {
        return try parseMethodDescriptor(descriptor)
    } catch {
        throw UnsupportedDiagnostic(
            context: context, offset: offset,
            message: "malformed method descriptor `\(descriptor)`")
    }
}

private func applyInvoke(
    _ insn: Instruction, to frame: inout Frame, classFile: ClassFile,
    hierarchy: ClassHierarchy, context: MethodContext, source: String, offset: Int,
    fail: (String) -> UnsupportedDiagnostic
) throws {
    func pop() throws -> JvmType {
        guard let top = frame.stack.popLast() else {
            throw fail("operand stack underflow")
        }
        return top
    }
    let isStatic = insn.opcode == .invokestatic
    let parsed: ParsedMethodDescriptor
    let owner: String
    switch insn.operand {
    case .constantPool(let index):
        let entry = try poolEntry(classFile, at: index, source: source, offset: offset)
        switch (insn.opcode, entry) {
        case (.invokeinterface, .interfaceMethodref(let className, let nat)),
            (.invokevirtual, .methodref(let className, let nat)),
            // invokespecial/invokestatic may name interface methods
            // (super-calls, private interface methods, interface statics).
            (.invokespecial, .methodref(let className, let nat)),
            (.invokespecial, .interfaceMethodref(let className, let nat)),
            (.invokestatic, .methodref(let className, let nat)),
            (.invokestatic, .interfaceMethodref(let className, let nat)):
            owner = try classFile.pool.className(at: className, source: source)
            let (_, descriptor) = try classFile.pool.nameAndType(at: nat, source: source)
            parsed = try methodDescriptorType(descriptor, context: context, offset: offset)
        default:
            throw fail("\(insn.opcode.mnemonic) of non-method constant")
        }
    case .invokeInterface(let index, _):
        let entry = try poolEntry(classFile, at: index, source: source, offset: offset)
        guard case .interfaceMethodref(let className, let nat) = entry else {
            throw fail("invokeinterface of non-interface-method constant")
        }
        owner = try classFile.pool.className(at: className, source: source)
        let (_, descriptor) = try classFile.pool.nameAndType(at: nat, source: source)
        parsed = try methodDescriptorType(descriptor, context: context, offset: offset)
    default:
        throw fail("\(insn.opcode.mnemonic) without constant")
    }
    for want in parsed.parameters.reversed() {
        let got = try pop()
        if got == .object("java/lang/Object"), case .object = want {
            continue
        }
        guard hierarchy.verifies(from: got, to: want) else {
            throw fail("argument \(got) not assignable to \(want)")
        }
    }
    if !isStatic {
        let receiver = try pop()
        guard receiver.isReference else {
            throw fail("non-reference receiver (\(receiver))")
        }
        let ownerType: JvmType = owner.first == "["
            ? try fieldDescriptorType(owner, context: context, offset: offset) : .object(owner)
        // A widened Object (from a merge) is accepted, as for arguments.
        if receiver != .null, !hierarchy.isWidened(receiver),
            !hierarchy.verifies(from: receiver, to: ownerType)
        {
            throw fail("receiver \(receiver) not assignable to \(ownerType)")
        }
    }
    if let ret = parsed.returns {
        frame.stack.append(ret)
    }
}
