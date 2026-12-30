/// Natural loops, found from the dominators.
///
/// An edge whose target dominates its source goes back to a loop's header.
/// The loop is the header and every block that reaches the source of such an
/// edge without passing the header. Edges with the same header make one loop.
/// A cycle without a header that dominates it (irreducible) is no loop here.
public struct Loop: Equatable, Sendable {
    public var header: Int
    /// The blocks with an edge back to the header, in code order.
    public var latches: [Int]
    /// The header included.
    public var blocks: Set<Int>

    /// Whether no other loop is inside this one.
    public func isInnermost(among loops: [Loop]) -> Bool {
        !loops.contains { $0.header != header && blocks.contains($0.header) }
    }
}

/// In the code order of their headers.
public func loops(of function: Function, dominators: [Int: Set<Int>]) -> [Loop] {
    var predecessors: [Int: [Int]] = [:]
    for block in function.blocks {
        for successor in block.successors { predecessors[successor, default: []].append(block.id) }
    }
    var latches: [Int: [Int]] = [:]
    for block in function.blocks {
        // A block that the entry does not reach dominates nothing.
        guard let dominating = dominators[block.id] else { continue }
        for successor in Set(block.successors) where dominating.contains(successor) {
            latches[successor, default: []].append(block.id)
        }
    }
    let order = Dictionary(uniqueKeysWithValues: function.blocks.enumerated().map { ($1.id, $0) })
    var result: [Loop] = []
    for (header, sources) in latches {
        var blocks: Set<Int> = [header]
        var work = sources
        while let next = work.popLast() {
            guard blocks.insert(next).inserted else { continue }
            work += predecessors[next] ?? []
        }
        result.append(Loop(header: header, latches: sources.sorted { order[$0]! < order[$1]! }, blocks: blocks))
    }
    return result.sorted { order[$0.header]! < order[$1.header]! }
}

/// A loop that counts a value up by a constant to a bound that does not
/// change in it, and that runs nothing but arithmetic and memory accesses:
///
///     header: i = phi [start, outside], [i + step, latch]
///             ... branch on i < bound (in either spelling)
///
/// `bound` is a value from outside the loop, or the length of an array from
/// outside the loop that the header reads. The header does nothing else that
/// could matter if it ran twice for one value of `i`. No exception is caught
/// in the loop, and no handler starts in it.
public struct CountedLoop: Equatable, Sendable {
    public var loop: Loop
    public var latch: Int
    /// The header's phi.
    public var counter: Value
    public var step: Int64
    public var bound: Value
    /// For a bound that is an array length: the array.
    public var array: Value?
    /// Which successor of the header stays in the loop, and which leaves.
    public var inside: Int
    public var outside: Int
}

/// The operations a strip-mined loop may run: no call, allocation, lock or
/// throw, and nothing that the runtime answers.
private let stripKinds: Set<OperationKind> = [
    .fieldRead, .fieldWrite, .staticRead, .staticWrite, .arrayRead, .arrayWrite, .arrayLength, .division,
]

public func countedLoop(_ loop: Loop, in function: Function, among loops: [Loop]) -> CountedLoop? {
    guard loop.latches.count == 1, loop.isInnermost(among: loops) else { return nil }
    let latch = loop.latches[0]
    let blocks = Dictionary(uniqueKeysWithValues: function.blocks.map { ($0.id, $0) })
    guard let header = blocks[loop.header], header.caught == nil,
        case .branch(let tested, let then, let otherwise) = header.terminator, then != otherwise
    else { return nil }
    // The values that the loop makes, and the operation that makes each.
    var made: [Value: (block: Int, operation: Operation)] = [:]
    var loopValues: Set<Value> = []
    for id in loop.blocks {
        guard let block = blocks[id], block.caught == nil else { return nil }
        loopValues.formUnion(block.phis.map(\.result))
        for operation in block.operations {
            switch operation {
            case .binary(_, _, _, let result), .convert(_, _, let result), .compareLong(_, _, let result):
                made[result] = (id, operation)
            case .java(let java):
                guard stripKinds.contains(java.kind), java.handlers.allSatisfy({ !loop.blocks.contains($0) }) else {
                    return nil
                }
                if let result = java.result { made[result] = (id, operation) }
            }
        }
    }
    loopValues.formUnion(made.keys)
    func invariant(_ value: Value) -> Bool { !loopValues.contains(value) }
    // The header may read the length of the bound's array, and compute.
    for operation in header.operations {
        if case .java(let java) = operation, java.kind != .arrayLength { return nil }
    }
    // `lcmp` and a test of its result against 0 compare the longs.
    var comparison = tested
    if case .constant(0, _) = comparison.right, let made = made[comparison.left], made.block == header.id,
        case .compareLong(let left, let right, _) = made.operation
    {
        comparison = Comparison(predicate: comparison.predicate, left: left, right: right)
    }
    let inLoop = [then, otherwise].map(loop.blocks.contains)
    guard inLoop[0] != inLoop[1] else { return nil }
    let (inside, outside) = inLoop[0] ? (then, otherwise) : (otherwise, then)
    // The loop goes on while counter < bound.
    let counter: Value
    let bound: Value
    switch (comparison.predicate, inLoop[0]) {
    case (.slt, true), (.sge, false): (counter, bound) = (comparison.left, comparison.right)
    case (.sgt, true), (.sle, false): (counter, bound) = (comparison.right, comparison.left)
    default: return nil
    }
    guard counter.type == .i32 || counter.type == .i64, bound.type == counter.type,
        let phi = header.phis.first(where: { $0.result == counter }),
        let back = phi.incoming.first(where: { $0.from == .block(latch) }),
        phi.incoming.allSatisfy({ $0.from == .block(latch) || !loop.blocks.contains(edgeSource($0.from)) }),
        phi.incoming.filter({ $0.from == .block(latch) }).count == 1,
        case .binary(.add, let left, let right, _)? = made[back.value]?.operation
    else { return nil }
    let step: Int64
    switch (left, right) {
    case (counter, .constant(let value, _)), (.constant(let value, _), counter): step = value
    default: return nil
    }
    guard step > 0, step <= 1 << 16 else { return nil }
    var array: Value?
    if !invariant(bound) {
        guard let length = made[bound], length.block == header.id,
            case .java(let java) = length.operation, java.kind == .arrayLength,
            let operand = java.operands.first, invariant(operand)
        else { return nil }
        array = operand
    }
    // With a step of 1 the counter can't pass the bound. With a larger one it
    // could wrap around and go on, which only a constant bound rules out.
    if step > 1 {
        let max: Int64 = counter.type == .i32 ? Int64(Int32.max) : Int64.max
        guard case .constant(let limit, _) = bound, limit <= max - step + 1 else { return nil }
    }
    return CountedLoop(
        loop: loop, latch: latch, counter: counter, step: step, bound: bound, array: array, inside: inside,
        outside: outside)
}

private func edgeSource(_ edge: Edge) -> Int {
    switch edge {
    case .entry: -1
    case .block(let id), .throwing(let id): id
    }
}
