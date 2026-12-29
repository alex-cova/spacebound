import ClassFile
import Optimizer

/// LLVM code for the optimizer's IR.
///
/// The IR's own values are LLVM values named `%ir.N`. A `JavaOperation` is
/// lowered by the direct emitter, which takes its operands from the stack
/// slots and leaves the result there, so that checks, hooks, exceptions and
/// trace tables are the same on both paths. A phi is a stack variable that
/// each edge stores to; `mem2reg` makes it a phi again.
extension MethodEmitter {
    mutating func run(
        _ function: Function,
        declares: inout Set<String>,
        fieldGlobals: inout [String: String],
        stringConstants: inout [(label: String, value: [UInt8])],
        stringStaticInits: inout [(global: String, value: [UInt8])]
    ) throws -> [UInt8] {
        self.declares = declares
        self.fieldGlobals = fieldGlobals
        self.stringConstants = stringConstants
        self.stringStaticInits = stringStaticInits
        defer {
            declares = self.declares
            fieldGlobals = self.fieldGlobals
            stringConstants = self.stringConstants
            stringStaticInits = self.stringStaticInits
        }
        emitPrologue()

        var instructions: [Int: Instruction] = [:]
        instructions.reserveCapacity(code.instructions.count)
        for instruction in code.instructions { instructions[instruction.offset] = instruction }
        var blockEnds: [Int: Int] = [:]
        blockEnds.reserveCapacity(analysis.blocks.count)
        var lastForBlock: [Int: Instruction] = [:]
        lastForBlock.reserveCapacity(analysis.blocks.count)
        var instructionIndex = 0
        for block in analysis.blocks {
            blockEnds[block.start] = block.end
            var last: Instruction?
            while instructionIndex < code.instructions.count,
                code.instructions[instructionIndex].offset < block.end
            {
                last = code.instructions[instructionIndex]
                instructionIndex += 1
            }
            if let last { lastForBlock[block.start] = last }
        }
        // What each edge stores, and the values that are never null.
        var copies: [(edge: Edge, to: Int, phi: Value, value: Value)] = []
        var nonNull: Set<Value> = [.parameter("this", .ptr)]
        var facts = CheckFacts(function)
        for block in function.blocks {
            for phi in block.phis {
                emitAlloca("  \(slotName(of: phi.result)) = alloca \(llvmType(phi.result.type))")
                for incoming in phi.incoming {
                    copies.append((incoming.from, block.id, phi.result, incoming.value))
                }
            }
            for case .java(let operation) in block.operations {
                if [.allocation, .arrayAllocation, .constantObject].contains(operation.kind),
                    let result = operation.result
                {
                    nonNull.insert(result)
                }
            }
        }
        var normal: [Int: [(phi: Value, value: Value)]] = [:]
        var throwing: [Int: [(phi: Value, value: Value)]] = [:]
        for copy in copies {
            switch copy.edge {
            case .entry: normal[-1, default: []].append((copy.phi, copy.value))
            case .block(let from): normal[from, default: []].append((copy.phi, copy.value))
            case .throwing(let offset): throwing[offset, default: []].append((copy.phi, copy.value))
            }
        }
        func store(_ copies: [(phi: Value, value: Value)]?, _ emitter: inout MethodEmitter) {
            for copy in copies ?? [] {
                emitter.emit(
                    "  store \(emitter.llvmType(copy.phi.type)) \(emitter.text(copy.value)), ptr \(emitter.slotName(of: copy.phi))")
            }
        }

        store(normal[-1], &self)
        emit("  br label %L\(function.blocks[0].id)")
        for block in function.blocks {
            emit("L\(block.id):")
            values.startBlock(knownLocal: nil)
            // What holds however control got here.
            var known = facts.entering(block)
            for phi in block.phis {
                emit("  \(text(phi.result)) = load \(llvmType(phi.result.type)), ptr \(slotName(of: phi.result))")
            }
            if let caught = block.caught {
                emit("  \(text(caught)) = call ptr @spacebound_catch_value()")
            }
            var last: Instruction?
            for operation in block.operations {
                switch operation {
                case .binary(let op, let left, let right, let result):
                    emit("  \(text(result)) = \(op.rawValue) \(llvmType(left.type)) \(text(left)), \(text(right))")
                case .convert(let conversion, let value, let result):
                    let op = conversion == .signExtend ? "sext" : "trunc"
                    emit("  \(text(result)) = \(op) \(llvmType(value.type)) \(text(value)) to \(llvmType(result.type))")
                case .compareLong(let left, let right, let result):
                    let name = text(result)
                    emit("  \(name).gt = icmp sgt i64 \(text(left)), \(text(right))")
                    emit("  \(name).lt = icmp slt i64 \(text(left)), \(text(right))")
                    emit("  \(name).g = zext i1 \(name).gt to i32")
                    emit("  \(name).l = zext i1 \(name).lt to i32")
                    emit("  \(name) = sub i32 \(name).g, \(name).l")
                case .java(let java):
                    guard let instruction = instructions[java.offset], var frame = analysis.frames[java.offset]
                    else { throw fail("internal error: no dataflow frame", at: java.offset) }
                    last = instruction
                    store(throwing[java.offset], &self)
                    values.startInstruction()
                    line = code.lineNumber(at: java.offset)
                    let base = frame.stack.count - java.operands.count
                    for (position, operand) in java.operands.enumerated() {
                        storeSlot(operand, at: base + position)
                        if nonNull.contains(operand) || known.nonNull.contains(operand) {
                            values.setNonNull(slot(base + position))
                        }
                    }
                    initializedClasses = known.initialized
                    provenClasses = []
                    try emitInsn(instruction, frame: &frame)
                    known.initialized.formUnion(provenClasses)
                    for (position, operand) in java.operands.enumerated() where operand.type == .ptr {
                        if values.isNonNull(slot: slot(base + position)) { known.nonNull.insert(operand) }
                    }
                    if let result = java.result { loadSlot(result, at: base) }
                }
            }
            facts.leaving(block, with: known)
            if block.terminator == .thrown { continue }
            if blockEnds[block.id] != nil, let instruction = lastForBlock[block.id] {
                last = instruction
                line = code.lineNumber(at: instruction.offset)
            }
            if let last, branchesBackward(last) { emitCollectorPoll() }
            store(normal[block.id], &self)
            switch block.terminator {
            case .jump(let target):
                emit("  br label %L\(target)")
            case .branch(let comparison, let then, let otherwise):
                emit(
                    "  %ir.c\(block.id) = icmp \(comparison.predicate.rawValue) \(llvmType(comparison.left.type)) "
                        + "\(text(comparison.left)), \(text(comparison.right))")
                emit("  br i1 %ir.c\(block.id), label %L\(then), label %L\(otherwise)")
            case .select(let value, let cases, let otherwise):
                let list = cases.map { "i32 \($0.match), label %L\($0.target)" }.joined(separator: " ")
                emit("  switch i32 \(text(value)), label %L\(otherwise) [ \(list) ]")
            case .return(let value):
                emitSyncMethodExit()
                emit(value.map { "  ret \(llvmType($0.type)) \(text($0))" } ?? "  ret void")
            case .thrown:
                break
            }
        }
        return emitTrailer()
    }

    private func llvmType(_ type: ValueType) -> String {
        switch type {
        case .i32, .f32: "i32"
        case .i64, .f64: "i64"
        case .ptr: "ptr"
        }
    }

    private func text(_ value: Value) -> String {
        switch value {
        case .constant(let number, let type):
            type.isWide ? "\(number)" : "\(Int32(truncatingIfNeeded: number))"
        case .null: "null"
        case .parameter(let name, _): "%\(name)"
        case .result(let number, _): "%ir.\(number)"
        }
    }

    private func slotName(of phi: Value) -> String {
        text(phi) + ".phi"
    }

    /// Puts a value on the emitter's operand stack.
    private mutating func storeSlot(_ value: Value, at depth: Int) {
        var bits = text(value)
        switch value {
        case .constant(let number, _): bits = "\(number)"
        case .null: bits = "0"
        case .parameter, .result:
            if !value.type.isWide {
                bits = fresh("%ir.w")
                let op = value.type == .ptr ? "ptrtoint" : value.type == .i32 ? "sext" : "zext"
                emit("  \(bits) = \(op) \(llvmType(value.type)) \(text(value)) to i64")
            }
        }
        emit("  store i64 \(bits), ptr \(slot(depth))")
    }

    private mutating func loadSlot(_ result: Value, at depth: Int) {
        if result.type.isWide {
            emit("  \(text(result)) = load i64, ptr \(slot(depth))")
            return
        }
        let bits = fresh("%ir.w")
        emit("  \(bits) = load i64, ptr \(slot(depth))")
        let op = result.type == .ptr ? "inttoptr" : "trunc"
        emit("  \(text(result)) = \(op) i64 \(bits) to \(llvmType(result.type))")
    }
}

/// What the checks of a method have proved. Nothing takes a proof back: a
/// value doesn't change, and a class stays initialized.
private struct CheckFacts {
    struct Known {
        var nonNull: Set<Value> = []
        var initialized: Set<String> = []

        mutating func keepOnly(_ other: Known) {
            nonNull.formIntersection(other.nonNull)
            initialized.formIntersection(other.initialized)
        }
    }

    private let dominators: [Int: Set<Int>]
    /// The blocks that lead to each block, and whether by throwing.
    private var predecessors: [Int: [(from: Int, throwing: Bool)]] = [:]
    private let blocks: [Int: Block]
    private var entries: [Int: Known] = [:]
    private var exits: [Int: Known] = [:]

    init(_ function: Function) {
        dominators = Optimizer.dominators(of: function)
        blocks = Dictionary(uniqueKeysWithValues: function.blocks.map { ($0.id, $0) })
        for block in function.blocks {
            for successor in block.terminator.successors {
                predecessors[successor, default: []].append((block.id, false))
            }
            for case .java(let java) in block.operations {
                for handler in java.handlers { predecessors[handler, default: []].append((block.id, true)) }
            }
        }
    }

    /// Blocks are asked for in code order. One further down that isn't done
    /// yet takes nothing away if it can only be reached through this block,
    /// as the end of a loop.
    mutating func entering(_ block: Block) -> Known {
        var result: Known?
        for (from, throwing) in predecessors[block.id] ?? [] {
            var incoming: Known
            // An operation can throw before any check of its block.
            if let done = throwing ? entries[from] : exits[from] {
                incoming = done
                if !throwing, let value = nonNullValue(from: from, to: block.id) { incoming.nonNull.insert(value) }
            } else if dominators[from]?.contains(block.id) == true {
                continue
            } else {
                incoming = Known()
            }
            if result == nil { result = incoming } else { result!.keepOnly(incoming) }
        }
        entries[block.id] = result ?? Known()
        return entries[block.id]!
    }

    mutating func leaving(_ block: Block, with known: Known) {
        exits[block.id] = known
    }

    /// The value that an `ifnull` or `ifnonnull` shows to be there on one side.
    private func nonNullValue(from: Int, to: Int) -> Value? {
        guard case .branch(let comparison, let then, let otherwise) = blocks[from]?.terminator,
            comparison.right == .null, then != otherwise
        else { return nil }
        return to == (comparison.predicate == .ne ? then : otherwise) ? comparison.left : nil
    }
}
