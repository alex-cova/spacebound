import Analysis
import ClassFile

/// Where the values on the stack come from, for the messages of
/// `NullPointerException`. The rules are those of `ExceptionMessageBuilder` in
/// HotSpot: it goes through the code in its order until it comes to the
/// instruction that failed, and mostly only once. A value that can come from
/// two places has no source.
final class StackSources {
    struct State {
        /// The offsets of the instructions that made the values, or -1.
        var values: [Int]
        /// A bit for each local variable that the code before has written. All
        /// of those from 63 on count as written.
        var written: UInt64 = 0

        func isWritten(_ slot: Int) -> Bool { slot > 63 || written & (1 << UInt64(slot)) != 0 }

        mutating func write(_ slot: Int) {
            if slot < 64 { written |= 1 << UInt64(slot) }
        }

        mutating func merge(_ other: State) {
            for index in values.indices where index >= other.values.count || values[index] != other.values[index] {
                values[index] = -1
            }
            written |= other.written
        }
    }

    /// The state before each instruction when the search first came to it.
    private(set) var states: [Int: State] = [:]
    private(set) var instructions: [Int: Instruction] = [:]

    init(code: CodeAttribute, analysis: MethodAnalysis, pushes: (Instruction) -> Int) {
        var entry: [Int: State] = [0: State(values: [])]
        for handler in code.exceptionTable { entry[handler.handlerPC] = State(values: [handler.handlerPC]) }
        var ends: [Int: [Int]] = [:]
        for block in analysis.blocks { ends[block.end] = block.successors }
        func arrive(at offset: Int, with state: State) {
            if entry[offset] == nil { entry[offset] = state } else { entry[offset]!.merge(state) }
        }
        instructions.reserveCapacity(code.instructions.count)
        for insn in code.instructions { instructions[insn.offset] = insn }
        while true {
            let known = entry.count
            var isMissing = false
            for (index, insn) in code.instructions.enumerated() {
                guard var state = entry[insn.offset], let frame = analysis.frames[insn.offset],
                    frame.stack.count == state.values.count
                else {
                    isMissing = isMissing || analysis.frames[insn.offset] != nil
                    continue
                }
                if states[insn.offset] == nil { states[insn.offset] = state }
                let next = index + 1 < code.instructions.count ? code.instructions[index + 1].offset : code.code.count
                Self.apply(
                    insn, to: &state, frame: frame, after: analysis.frames[next]?.stack.count, pushes: pushes(insn))
                if let successors = ends[next] {
                    for successor in successors { arrive(at: successor, with: state) }
                } else {
                    arrive(at: next, with: state)
                }
            }
            if !isMissing || entry.count == known { return }
        }
    }

    private static func apply(
        _ insn: Instruction, to state: inout State, frame: Frame, after: Int?, pushes: Int
    ) {
        let count = state.values.count
        /// The number of values that make up the last `slots` of the stack below `skipped` ones.
        func values(in slots: Int, below skipped: Int) -> Int {
            guard count > skipped else { return 0 }
            return slots == 2 && !frame.stack[count - 1 - skipped].isCategory2 ? 2 : 1
        }
        func copy(_ copied: Int, under skipped: Int) {
            guard copied + skipped <= count else { return }
            state.values.insert(contentsOf: state.values.suffix(copied), at: count - copied - skipped)
        }
        switch insn.opcode {
        case .dup: copy(1, under: 0)
        case .dupX1: copy(1, under: 1)
        case .dupX2: copy(1, under: values(in: 2, below: 1))
        case .dup2: copy(values(in: 2, below: 0), under: 0)
        case .dup2X1: copy(values(in: 2, below: 0), under: 1)
        case .dup2X2:
            let copied = values(in: 2, below: 0)
            copy(copied, under: values(in: 2, below: copied))
        case .swap: if count > 1 { state.values.swapAt(count - 1, count - 2) }
        case .checkcast, .nop, .goto_, .gotoW: break
        case .iinc: writtenSlot(insn).map { state.write($0) }
        case .tableswitch, .lookupswitch: state.values.removeLast(min(1, count))
        default:
            if let slot = writtenSlot(insn) {
                state.write(slot)
                if frame.stack.last?.isCategory2 == true { state.write(slot + 1) }
            }
            guard let after else { return }
            state.values.removeLast(min(count, max(0, count + pushes - after)))
            if pushes > 0 { state.values.append(insn.offset) }
        }
    }

    private static func writtenSlot(_ insn: Instruction) -> Int? {
        switch insn.opcode {
        case .istore, .lstore, .fstore, .dstore, .astore:
            if case .localSlot(let slot) = insn.operand { return slot }
            return nil
        case .iinc:
            if case .increment(let slot, _) = insn.operand { return slot }
            return nil
        case .istore0, .lstore0, .fstore0, .dstore0, .astore0: return 0
        case .istore1, .lstore1, .fstore1, .dstore1, .astore1: return 1
        case .istore2, .lstore2, .fstore2, .dstore2, .astore2: return 2
        case .istore3, .lstore3, .fstore3, .dstore3, .astore3: return 3
        default: return nil
        }
    }
}

/// Keeps the sources of a method once a message needs them.
final class StackSourcesCache {
    var sources: StackSources?
    var names: [LocalVariableName]?
}

extension MethodEmitter {
    private var stackSources: StackSources {
        if let known = sourcesCache.sources { return known }
        let sources = StackSources(code: code, analysis: analysis, pushes: stackPushes)
        sourcesCache.sources = sources
        return sources
    }

    /// HotSpot's because-clause for the reference `receiverFromTop` values
    /// below the top of the stack before `offset`. It is empty where the JVM
    /// cannot tell what was null either.
    func nullBecause(at offset: Int, receiverFromTop: Int) -> String {
        guard let (text, isCall) = nullSource(at: offset, fromTop: receiverFromTop, detail: 5, isInner: false)
        else { return "" }
        return isCall ? " because the return value of \"\(text)\" is null" : " because \"\(text)\" is null"
    }

    /// The expression of a value, and whether it is a call.
    private func nullSource(at offset: Int, fromTop: Int, detail: Int, isInner: Bool) -> (String, Bool)? {
        let sources = stackSources
        guard detail > 0, let state = sources.states[offset], fromTop < state.values.count else { return nil }
        let source = state.values[state.values.count - 1 - fromTop]
        guard let insn = sources.instructions[source] else { return nil }
        func inner(_ fromTop: Int, detail: Int, isInner: Bool) -> String? {
            nullSource(at: source, fromTop: fromTop, detail: detail, isInner: isInner)?.0
        }
        func local(_ slot: Int) -> (String, Bool) {
            (localName(slot, at: source, isWritten: state.isWritten(slot)), false)
        }
        switch insn.opcode {
        case .iload0, .aload0: return local(0)
        case .iload1, .aload1: return local(1)
        case .iload2, .aload2: return local(2)
        case .iload3, .aload3: return local(3)
        case .iload, .aload:
            guard case .localSlot(let slot) = insn.operand else { return nil }
            return local(slot)
        case .aconstNull: return ("null", false)
        case .iconstM1, .iconst0, .iconst1, .iconst2, .iconst3, .iconst4, .iconst5:
            return ("\(Int(insn.opcode.rawValue) - Int(Opcode.iconst0.rawValue))", false)
        case .bipush, .sipush:
            guard case .immediate(let number) = insn.operand else { return nil }
            return ("\(number)", false)
        case .iaload, .faload, .aaload, .baload, .caload, .saload, .laload, .daload:
            let array = inner(1, detail: detail - 1, isInner: isInner) ?? "<array>"
            return ("\(array)[\(inner(0, detail: detail, isInner: true) ?? "...")]", false)
        case .getstatic, .getfield:
            guard case .constantPool(let index) = insn.operand, let entry = try? poolEntry(index),
                case .fieldref(let owner, let nameAndType) = entry, let owner = try? className(at: owner),
                let (field, _) = try? self.nameAndType(at: nameAndType)
            else { return nil }
            if insn.opcode == .getstatic { return ("\(npeTypeName(owner)).\(field)", false) }
            let object = inner(0, detail: detail - 1, isInner: isInner)
            return (object.map { "\($0).\(field)" } ?? field, false)
        case .invokevirtual, .invokespecial, .invokestatic, .invokeinterface:
            guard let (owner, name, descriptor) = invokeTarget(insn) else { return nil }
            return ("\(npeTypeName(owner)).\(npeMethodSignature(name: name, descriptor: descriptor))", !isInner)
        default: return nil
        }
    }

    /// What the JVM calls a local variable: its name if the class file has it.
    private func localName(_ slot: Int, at offset: Int, isWritten: Bool) -> String {
        if sourcesCache.names == nil { sourcesCache.names = code.localVariableNames }
        let named = sourcesCache.names!.first { $0.slot == slot && $0.start <= offset && offset < $0.end }
        if let named, let name = try? utf8(at: named.nameIndex) { return name }
        let isStatic = method.accessFlags & 0x0008 != 0
        if !isStatic, slot == 0 { return "this" }
        var next = isStatic ? 0 : 1
        for (index, type) in parsed.parameters.enumerated() where !isWritten {
            let width = type.isCategory2 ? 2 : 1
            if slot >= next, slot < next + width { return "<parameter\(index + 1)>" }
            next += width
        }
        return "<local\(slot)>"
    }
}
