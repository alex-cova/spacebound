import ClassFile

/// One straight-line block: instruction offsets `[start, end)`.
public struct BasicBlock: Sendable {
    public let id: Int
    /// Bytecode offset of the first instruction.
    public let start: Int
    /// Bytecode offset just past the last instruction.
    public let end: Int
    /// Offsets of the first instruction of each successor block.
    public let successors: [Int]
    /// Whether control can pass the last instruction of the method.
    public let fallsOffTheEnd: Bool

    public init(id: Int, start: Int, end: Int, successors: [Int], fallsOffTheEnd: Bool = false) {
        self.id = id
        self.start = start
        self.end = end
        self.successors = successors
        self.fallsOffTheEnd = fallsOffTheEnd
    }
}

/// Split decoded instructions into basic blocks. Branch targets and handler
/// entry points that are not instruction starts throw: that bytecode fails
/// verification.
public func buildBasicBlocks(
    _ instructions: [Instruction], context: MethodContext, source _: String,
    handlerPCs: [Int] = []
) throws -> [BasicBlock] {
    guard !instructions.isEmpty else { return [] }
    let indexByOffset = Dictionary(uniqueKeysWithValues: instructions.enumerated().map { ($1.offset, $0) })
    var leaders: Set<Int> = [instructions[0].offset]
    for pc in handlerPCs {
        guard indexByOffset[pc] != nil else {
            throw UnsupportedDiagnostic(
                context: context, offset: pc,
                message: "exception handler target \(pc) is not an instruction start")
        }
        leaders.insert(pc)
    }
    for (i, insn) in instructions.enumerated() {
        let targets = branchTargets(of: insn)
        for target in targets {
            guard indexByOffset[target] != nil else {
                throw UnsupportedDiagnostic(
                    context: context, offset: insn.offset,
                    message: "branch target \(target) is not an instruction start")
            }
            leaders.insert(target)
        }
        if isControl(insn.opcode), i + 1 < instructions.count {
            leaders.insert(instructions[i + 1].offset)
        }
    }
    let starts = leaders.sorted()
    var blocks: [BasicBlock] = []
    var current: [Instruction] = []
    var currentStart = starts[0]
    func flush() {
        guard !current.isEmpty else { return }
        let last = current[current.count - 1]
        let end = last.offset + last.length
        let targets = successors(of: last)
        let successors = targets.filter { indexByOffset[$0] != nil }
        blocks.append(BasicBlock(
            id: blocks.count, start: currentStart, end: end, successors: successors,
            fallsOffTheEnd: successors.count < targets.count))
        current = []
    }
    for insn in instructions {
        if leaders.contains(insn.offset), !current.isEmpty {
            flush()
        }
        if current.isEmpty {
            currentStart = insn.offset
        }
        current.append(insn)
    }
    flush()
    return blocks
}

private func successors(of last: Instruction) -> [Int] {
    switch last.opcode {
    case .goto_, .gotoW:
        return [branchTarget(of: last)]
    case .ifeq, .ifne, .iflt, .ifge, .ifgt, .ifle,
        .ifIcmpeq, .ifIcmpne, .ifIcmplt, .ifIcmpge, .ifIcmpgt, .ifIcmple,
        .ifAcmpeq, .ifAcmpne, .ifnull, .ifnonnull, .jsr:
        return [branchTarget(of: last), last.offset + last.length]
    case .tableswitch:
        if case .tableSwitch(let defaultTarget, _, _, let targets) = last.operand {
            return targets + [defaultTarget]
        }
        return []
    case .lookupswitch:
        if case .lookupSwitch(let defaultTarget, let pairs) = last.operand {
            return pairs.map(\.target) + [defaultTarget]
        }
        return []
    case .ireturn, .lreturn, .freturn, .dreturn, .areturn, .return_, .athrow, .ret:
        return []
    default:
        return [last.offset + last.length]
    }
}

private func branchTargets(of insn: Instruction) -> [Int] {
    switch insn.operand {
    case .branch(let target): return [target]
    case .tableSwitch(let defaultTarget, _, _, let targets): return targets + [defaultTarget]
    case .lookupSwitch(let defaultTarget, let pairs): return pairs.map(\.target) + [defaultTarget]
    default: return []
    }
}

private func branchTarget(of insn: Instruction) -> Int {
    branchTargets(of: insn)[0]
}

private func isControl(_ opcode: Opcode) -> Bool {
    switch opcode {
    case .ifeq, .ifne, .iflt, .ifge, .ifgt, .ifle,
        .ifIcmpeq, .ifIcmpne, .ifIcmplt, .ifIcmpge, .ifIcmpgt, .ifIcmple,
        .ifAcmpeq, .ifAcmpne, .goto_, .jsr, .ifnull, .ifnonnull, .gotoW,
        .tableswitch, .lookupswitch,
        .ireturn, .lreturn, .freturn, .dreturn, .areturn, .return_, .athrow, .ret:
        return true
    default:
        return false
    }
}
