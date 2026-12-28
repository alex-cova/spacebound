extension Block {
    /// The blocks that control can go to from here, handlers included.
    public var successors: [Int] {
        terminator.successors
            + operations.flatMap { operation -> [Int] in
                if case .java(let java) = operation { java.handlers } else { [] }
            }
    }
}

/// For each block, those that every path from the entry to it goes through,
/// itself included.
public func dominators(of function: Function) -> [Int: Set<Int>] {
    guard let entry = function.blocks.first?.id else { return [:] }
    var predecessors: [Int: [Int]] = [:]
    for block in function.blocks {
        for successor in block.successors { predecessors[successor, default: []].append(block.id) }
    }
    var result: [Int: Set<Int>] = [entry: [entry]]
    var changed = true
    while changed {
        changed = false
        for block in function.blocks.dropFirst() {
            var common: Set<Int>?
            // One that nothing is known about yet takes nothing away.
            for predecessor in predecessors[block.id] ?? [] {
                guard let known = result[predecessor] else { continue }
                common = common?.intersection(known) ?? known
            }
            guard var common else { continue }
            common.insert(block.id)
            if result[block.id] != common {
                result[block.id] = common
                changed = true
            }
        }
    }
    return result
}
