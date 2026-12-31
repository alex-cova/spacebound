import ClassFile

/// Questions with one answer in a native program. The JDK asks them all over,
/// and what it does for the other answer never runs.
private func knownAnswer(_ insn: Instruction, in file: ClassFile) -> Known? {
    guard case .constantPool(let index) = insn.operand, let entry = try? file.pool.entry(at: index, source: file.thisClass)
    else { return nil }
    let owner: Int, member: Int
    switch (insn.opcode, entry) {
    case (.invokestatic, .methodref(let a, let b)), (.invokevirtual, .methodref(let a, let b)),
        (.getstatic, .fieldref(let a, let b)):
        (owner, member) = (a, b)
    default: return nil
    }
    guard let name = try? file.pool.nameAndType(at: member, source: file.thisClass).0,
        let owner = try? file.pool.className(at: owner, source: file.thisClass)
    else { return nil }
    switch (owner, name) {
    // JDK 21 has none unless the command line asks for one.
    case ("java/lang/System", "getSecurityManager"): return .null
    // Every thread is one of the system's. A program can ask null, which throws.
    case ("java/lang/Thread", "isVirtual") where isPlatformClassName(file.thisClass): return .int(0)
    case ("sun/nio/ch/NativeThread", "isVirtualThread"): return .int(0)
    // Virtual threads run on platform threads, without continuations.
    case ("jdk/internal/vm/ContinuationSupport", "isSupported"): return .int(0)
    // Nothing records events, and nothing logs what security code does.
    case (_, "isTurnedOn") where owner.hasPrefix("jdk/internal/event/"): return .int(0)
    case ("jdk/internal/event/EventHelper", "isLoggingSecurity"): return .int(0)
    // The module system's tables are the runtime's, not the boot layer's.
    case ("jdk/internal/misc/VM", "isModuleSystemInited"): return .int(0)
    // Assertions are off, as on a JVM without `-ea`.
    case (file.thisClass, "$assertionsDisabled") where isPlatformClassName(owner): return .int(1)
    default: return nil
    }
}

/// How many stack slots a question takes: its argument or its receiver.
private func questionSize(_ insn: Instruction, in file: ClassFile) -> Int {
    guard case .constantPool(let index) = insn.operand,
        case .methodref(_, let member)? = try? file.pool.entry(at: index, source: file.thisClass),
        let (_, descriptor) = try? file.pool.nameAndType(at: member, source: file.thisClass)
    else { return 0 }
    return descriptor.hasPrefix("(J)") ? 2 : insn.opcode == .invokevirtual ? 1 : 0
}

private enum Known: Equatable {
    case null
    case int(Int)
}

/// The class without the code behind branches that `knownAnswer` decides.
/// What is left has the offsets it had.
public func withoutDeadBranches(_ file: ClassFile) -> ClassFile {
    file.withCode { method in
        guard let code = method.code, code.instructions.contains(where: { knownAnswer($0, in: file) != nil }) else {
            return nil
        }
        return withoutDeadBranches(code, in: file)
    }
}

/// What is known when an instruction runs: the variables with one value, and
/// the value on top of the stack with the instruction that pushed it.
private struct Facts: Equatable {
    var variables: [Int: Known] = [:]
    var top: Known?
    var producer: Int?

    mutating func merge(_ other: Facts) {
        variables = variables.filter { other.variables[$0.key] == $0.value }
        if top != other.top || producer != other.producer { (top, producer) = (nil, nil) }
    }
}

private func withoutDeadBranches(_ code: CodeAttribute, in file: ClassFile) -> CodeAttribute? {
    let instructions = code.instructions
    guard !instructions.contains(where: { $0.opcode == .jsr || $0.opcode == .ret }) else { return nil }
    let indexes = Dictionary(uniqueKeysWithValues: instructions.enumerated().map { ($1.offset, $0) })
    var joins = Set(code.exceptionTable.map(\.handlerPC))
    for insn in instructions { joins.formUnion(branchTargets(of: insn)) }

    var facts: [Int: Facts] = [0: Facts()]
    var work = [0]
    func reach(_ index: Int, with new: Facts) {
        guard var old = facts[index] else {
            facts[index] = new
            work.append(index)
            return
        }
        let before = old
        old.merge(new)
        if old != before {
            facts[index] = old
            work.append(index)
        }
    }
    /// Whether the branch is taken, if that is known.
    func decision(at index: Int) -> Bool? {
        guard let known = facts[index]?.top, facts[index]?.producer != nil else { return nil }
        switch (instructions[index].opcode, known) {
        case (.ifnull, .null): return true
        case (.ifnonnull, .null): return false
        case (.ifeq, .int(let value)): return value == 0
        case (.ifne, .int(let value)): return value != 0
        default: return nil
        }
    }
    while let index = work.popLast() {
        let insn = instructions[index]
        guard var state = facts[index] else { continue }
        for handler in code.exceptionTable where handler.startPC <= insn.offset && insn.offset < handler.endPC {
            if let handler = indexes[handler.handlerPC] { reach(handler, with: Facts()) }
        }
        let taken = decision(at: index)
        let (top, producer) = (state.top, state.producer)
        (state.top, state.producer) = (nil, nil)
        if let answer = knownAnswer(insn, in: file) {
            (state.top, state.producer) = (answer, index)
        } else if insn.opcode == .nop {
            (state.top, state.producer) = (top, producer)
        } else if insn.opcode == .dup, top != nil {
            (state.top, state.producer) = (top, index)
        } else if let slot = loadedVariable(insn) {
            if let value = state.variables[slot] { (state.top, state.producer) = (value, index) }
        } else if let (slot, isWide) = storedVariable(insn) {
            state.variables[slot] = top
            if isWide { state.variables[slot + 1] = nil }
            // What `dup` copied is still there.
            if let producer, instructions[producer].opcode == .dup { (state.top, state.producer) = (top, producer) }
        } else if case .increment(let slot, _) = insn.operand {
            state.variables[slot] = nil
        }
        let targets = branchTargets(of: insn)
        for target in targets where taken != false {
            guard let next = indexes[target] else { return nil }
            var there = state
            (there.top, there.producer) = (nil, nil)
            reach(next, with: there)
        }
        if taken != true, !endsPath(insn.opcode) {
            guard index + 1 < instructions.count else { return nil }
            // Another path may bring another value.
            if joins.contains(instructions[index + 1].offset) { (state.top, state.producer) = (nil, nil) }
            reach(index + 1, with: state)
        }
    }

    var replaced: [Int: Opcode] = [:]
    var jumps = Set<Int>()
    for index in instructions.indices {
        guard let taken = decision(at: index), let producer = facts[index]?.producer else { continue }
        // Neither the value nor the branch is needed.
        replaced[producer] = switch questionSize(instructions[producer], in: file) {
        case 0: .nop
        case 1: .pop
        default: .pop2
        }
        if taken { jumps.insert(index) } else { replaced[index] = .nop }
    }
    guard !replaced.isEmpty else { return nil }
    var kept: [Instruction] = []
    for index in facts.keys.sorted() {
        let insn = instructions[index]
        if jumps.contains(index) {
            kept.append(Instruction(offset: insn.offset, opcode: .goto_, operand: insn.operand, wide: false, length: insn.length))
        } else if let opcode = replaced[index] {
            kept.append(Instruction(offset: insn.offset, opcode: opcode, operand: .none, wide: false, length: insn.length))
        } else {
            kept.append(insn)
        }
    }
    let live = Set(kept.map(\.offset))
    return CodeAttribute(
        maxStack: code.maxStack, maxLocals: code.maxLocals, code: code.code, instructions: kept,
        exceptionTable: code.exceptionTable.filter { live.contains($0.handlerPC) },
        attributes: code.attributes, lineNumbers: code.lineNumbers)
}

private func endsPath(_ opcode: Opcode) -> Bool {
    switch opcode {
    case .goto_, .gotoW, .tableswitch, .lookupswitch, .athrow,
        .ireturn, .lreturn, .freturn, .dreturn, .areturn, .return_:
        return true
    default: return false
    }
}

/// The variable that an `iload` or `aload` reads.
private func loadedVariable(_ insn: Instruction) -> Int? {
    switch insn.opcode {
    case .iload, .aload:
        if case .localSlot(let slot) = insn.operand { return slot }
        return nil
    case .iload0, .aload0: return 0
    case .iload1, .aload1: return 1
    case .iload2, .aload2: return 2
    case .iload3, .aload3: return 3
    default: return nil
    }
}

/// The variable that an instruction writes, and whether it takes two.
private func storedVariable(_ insn: Instruction) -> (slot: Int, isWide: Bool)? {
    let raw = Int(insn.opcode.rawValue)
    let first = Int(Opcode.istore.rawValue), short = Int(Opcode.istore0.rawValue)
    switch raw {
    case first ..< first + 5:
        guard case .localSlot(let slot) = insn.operand else { return nil }
        return (slot, raw == first + 1 || raw == first + 3)
    case short ..< short + 20:
        let kind = (raw - short) / 4
        return ((raw - short) % 4, kind == 1 || kind == 3)
    default: return nil
    }
}
