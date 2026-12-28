/// Constant folding, copy propagation and dead code removal.
///
/// Nothing here may change what a program does: a `JavaOperation` stays unless
/// it is a division that is known not to throw.
public func optimize(_ function: inout Function) {
    repeat {
        var changed = fold(&function)
        changed = removeUnreachable(&function) || changed
        simplifyPhis(&function)
        changed = removeUnused(&function) || changed
        if !changed { return }
    } while true
}

private func constant(_ number: Int64, _ type: ValueType) -> Value {
    .constant(type == .i32 ? Int64(Int32(truncatingIfNeeded: number)) : number, type)
}

private func number(_ value: Value) -> Int64? {
    if case .constant(let number, _) = value { number } else { nil }
}

/// The value of an operation on constants, or one of its operands where the
/// other leaves it as it is.
private func folded(_ op: BinaryOperator, _ left: Value, _ right: Value) -> Value? {
    let type = left.type
    if let a = number(left), let b = number(right) {
        let width: Int64 = type == .i32 ? 32 : 64
        let shift = b & (width - 1)
        let result: Int64 = switch op {
        case .add: a &+ b
        case .sub: a &- b
        case .mul: a &* b
        case .and: a & b
        case .or: a | b
        case .xor: a ^ b
        case .shl: a << shift
        case .ashr: a >> shift
        case .lshr:
            type == .i32
                ? Int64(UInt32(truncatingIfNeeded: a) >> UInt32(shift))
                : Int64(bitPattern: UInt64(bitPattern: a) >> UInt64(shift))
        }
        return constant(result, type)
    }
    switch (op, number(left), number(right)) {
    case (.add, 0, _), (.or, 0, _), (.xor, 0, _), (.mul, 1, _), (.and, -1, _): return right
    case (.add, _, 0), (.sub, _, 0), (.or, _, 0), (.xor, _, 0), (.mul, _, 1), (.and, _, -1),
        (.shl, _, 0), (.ashr, _, 0), (.lshr, _, 0):
        return left
    case (.mul, 0, _), (.mul, _, 0), (.and, 0, _), (.and, _, 0): return constant(0, type)
    default: return nil
    }
}

private func holds(_ comparison: Comparison) -> Bool? {
    if comparison.left == comparison.right {
        return [.eq, .sge, .sle].contains(comparison.predicate)
    }
    guard let a = number(comparison.left), let b = number(comparison.right) else { return nil }
    return switch comparison.predicate {
    case .eq: a == b
    case .ne: a != b
    case .slt: a < b
    case .sge: a >= b
    case .sgt: a > b
    case .sle: a <= b
    }
}

/// Replaces what is known and turns decided branches into jumps.
private func fold(_ function: inout Function) -> Bool {
    var replacements: [Value: Value] = [:]
    func resolve(_ value: Value) -> Value {
        var value = value
        while let next = replacements[value] { value = next }
        return value
    }
    var changed = false
    for index in function.blocks.indices {
        var kept: [Operation] = []
        for var operation in function.blocks[index].operations {
            operation.mapOperands(resolve)
            var result: (Value, Value)?
            switch operation {
            case .binary(let op, let left, let right, let value):
                if let known = folded(op, left, right) { result = (value, known) }
            case .convert(let conversion, let operand, let value):
                if let a = number(operand) {
                    result = (value, constant(a, conversion == .signExtend ? .i64 : .i32))
                }
            case .compareLong(let left, let right, let value):
                if let a = number(left), let b = number(right) {
                    result = (value, constant(a < b ? -1 : a > b ? 1 : 0, .i32))
                }
            case .java:
                break
            }
            if let (old, new) = result {
                replacements[old] = new
                changed = true
            } else {
                kept.append(operation)
            }
        }
        function.blocks[index].operations = kept
        function.blocks[index].terminator.mapOperands(resolve)
        switch function.blocks[index].terminator {
        case .branch(let comparison, let then, let otherwise):
            if let taken = holds(comparison) {
                function.blocks[index].terminator = .jump(taken ? then : otherwise)
                changed = true
            }
        case .select(let value, let cases, let otherwise):
            if let match = number(value) {
                let target = cases.first { Int64($0.match) == match }?.target ?? otherwise
                function.blocks[index].terminator = .jump(target)
                changed = true
            }
        case .jump, .return, .thrown:
            break
        }
    }
    // A phi can name a value of a block further down.
    if !replacements.isEmpty {
        for index in function.blocks.indices {
            for phi in function.blocks[index].phis.indices {
                for edge in function.blocks[index].phis[phi].incoming.indices {
                    let value = function.blocks[index].phis[phi].incoming[edge].value
                    function.blocks[index].phis[phi].incoming[edge].value = resolve(value)
                }
            }
            for position in function.blocks[index].operations.indices {
                function.blocks[index].operations[position].mapOperands(resolve)
            }
            function.blocks[index].terminator.mapOperands(resolve)
        }
    }
    return changed
}

/// Drops the blocks that nothing leads to, and what they bring to phis.
private func removeUnreachable(_ function: inout Function) -> Bool {
    guard let first = function.blocks.first else { return false }
    let blocks = Dictionary(uniqueKeysWithValues: function.blocks.map { ($0.id, $0) })
    var reached: Set<Int> = [first.id]
    var waiting = [first.id]
    while let id = waiting.popLast() {
        for successor in blocks[id]!.successors where reached.insert(successor).inserted {
            waiting.append(successor)
        }
    }
    var edges: [Int: Set<Edge>] = [first.id: [.entry]]
    for block in function.blocks where reached.contains(block.id) {
        for successor in block.terminator.successors { edges[successor, default: []].insert(.block(block.id)) }
        for case .java(let java) in block.operations {
            for handler in java.handlers { edges[handler, default: []].insert(.throwing(java.offset)) }
        }
    }
    var changed = reached.count != function.blocks.count
    function.blocks.removeAll { !reached.contains($0.id) }
    for index in function.blocks.indices {
        let known = edges[function.blocks[index].id] ?? []
        for phi in function.blocks[index].phis.indices {
            let before = function.blocks[index].phis[phi].incoming.count
            function.blocks[index].phis[phi].incoming.removeAll { !known.contains($0.from) }
            changed = changed || before != function.blocks[index].phis[phi].incoming.count
        }
    }
    return changed
}

/// Drops arithmetic whose result nothing reads.
private func removeUnused(_ function: inout Function) -> Bool {
    var used: Set<Value> = []
    for block in function.blocks {
        for phi in block.phis { used.formUnion(phi.incoming.map(\.value)) }
        for var operation in block.operations {
            operation.mapOperands {
                used.insert($0)
                return $0
            }
        }
        var terminator = block.terminator
        terminator.mapOperands {
            used.insert($0)
            return $0
        }
    }
    var changed = false
    for index in function.blocks.indices {
        let before = function.blocks[index].operations.count
        function.blocks[index].operations.removeAll { operation in
            switch operation {
            case .binary(_, _, _, let result), .convert(_, _, let result), .compareLong(_, _, let result):
                !used.contains(result)
            case .java:
                false
            }
        }
        changed = changed || before != function.blocks[index].operations.count
    }
    return changed
}
