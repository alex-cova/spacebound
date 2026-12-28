import Analysis

/// What a method may do, as far as its callers care. Each property says "may":
/// false and absent are proofs.
public struct Summary: Equatable, Sendable {
    /// Operations in the IR after cleanup.
    public var size = 0
    /// Parameters (the receiver is 0) whose object may be kept somewhere after
    /// the method returns, or handed to code that isn't known. Only the object
    /// itself: what it refers to is not followed.
    public var escapes: Set<Int> = []
    /// Parameters that may be what the method returns.
    public var returns: Set<Int> = []
    /// Parameters whose monitor may be taken.
    public var locks: Set<Int> = []
    public var mayThrow = false
    /// Stores to a field or an array, or takes a monitor. Volatile reads are
    /// not counted.
    public var writesHeap = false
    public var allocates = false
    public var makesCalls = false
    /// Calls code that nothing is known about, or may run a class initializer.
    public var runsUnknownCode = false

    public init() {}
}

/// A method to summarize, with what only the code generator knows about it.
public struct SummaryInput: Sendable {
    public var function: Function
    public var isSynchronized: Bool
    /// The calls, by instruction offset, that run one known compiled method.
    public var targets: [Int: MethodRef]
    /// The calls that do nothing, as `Object.<init>`.
    public var inert: Set<Int>
    /// The instructions that may run a class initializer.
    public var initializes: Set<Int>

    public init(
        function: Function, isSynchronized: Bool = false, targets: [Int: MethodRef] = [:],
        inert: Set<Int> = [], initializes: Set<Int> = []
    ) {
        self.function = function
        self.isSynchronized = isSynchronized
        self.targets = targets
        self.inert = inert
        self.initializes = initializes
    }
}

/// Summaries of all methods. A call of a method that is not among them may do
/// anything.
public func summarize(_ methods: [MethodRef: SummaryInput]) -> [MethodRef: Summary] {
    var summaries = methods.mapValues { _ in Summary() }
    var callers: [MethodRef: Set<MethodRef>] = [:]
    for (method, input) in methods {
        for target in input.targets.values { callers[target, default: []].insert(method) }
    }
    // Summaries only grow, from nothing, so calls in a circle settle.
    var waiting = Set(methods.keys)
    while let method = waiting.popFirst() {
        let summary = summarize(methods[method]!, given: summaries)
        if summary != summaries[method] {
            summaries[method] = summary
            waiting.formUnion(callers[method] ?? [])
        }
    }
    return summaries
}

private func summarize(_ input: SummaryInput, given known: [MethodRef: Summary]) -> Summary {
    var result = Summary()
    if input.isSynchronized {
        result.writesHeap = true
        result.mayThrow = true
        // A static method locks its class, which is no parameter.
        if input.function.parameters.first == .parameter("this", .ptr) { result.locks.insert(0) }
    }
    /// The parameters whose object a value may be.
    var origins: [Value: Set<Int>] = [:]
    for (index, parameter) in input.function.parameters.enumerated() where parameter.type == .ptr {
        origins[parameter] = [index]
    }
    func from(_ value: Value) -> Set<Int> { origins[value] ?? [] }
    var changed = true
    func flow(_ values: Set<Int>, into value: Value) {
        guard !values.isSubset(of: from(value)) else { return }
        origins[value, default: []].formUnion(values)
        changed = true
    }
    // Loops bring values back around, so go on until nothing moves.
    while changed {
        changed = false
        for block in input.function.blocks {
            for phi in block.phis {
                for incoming in phi.incoming { flow(from(incoming.value), into: phi.result) }
            }
            for case .java(let java) in block.operations {
                if java.kind == .typeCheck, let value = java.result, value.type == .ptr {
                    flow(from(java.operands[0]), into: value)
                }
                if java.kind == .call, let value = java.result, let target = input.targets[java.offset],
                    let callee = known[target]
                {
                    for index in callee.returns where index < java.operands.count {
                        flow(from(java.operands[index]), into: value)
                    }
                }
            }
        }
    }

    func unknown(_ operands: [Value]) {
        for operand in operands { result.escapes.formUnion(from(operand)) }
        result.runsUnknownCode = true
        result.writesHeap = true
        result.mayThrow = true
        result.allocates = true
    }
    for block in input.function.blocks {
        result.size += block.operations.count + 1
        for case .java(let java) in block.operations {
            if input.initializes.contains(java.offset) { unknown([]) }
            switch java.kind {
            case .call, .dynamicCall:
                if input.inert.contains(java.offset) { continue }
                result.makesCalls = true
                if java.checks.contains(.null) { result.mayThrow = true }
                guard java.kind == .call, let target = input.targets[java.offset], let callee = known[target] else {
                    unknown(java.operands)
                    continue
                }
                for (index, operand) in java.operands.enumerated() {
                    if callee.escapes.contains(index) { result.escapes.formUnion(from(operand)) }
                    if callee.locks.contains(index) { result.locks.formUnion(from(operand)) }
                }
                // A method that calls can run out of stack on entry.
                result.mayThrow = result.mayThrow || callee.mayThrow || callee.makesCalls
                result.writesHeap = result.writesHeap || callee.writesHeap
                result.allocates = result.allocates || callee.allocates
                result.runsUnknownCode = result.runsUnknownCode || callee.runsUnknownCode
            case .fieldRead:
                if java.checks.contains(.null) { result.mayThrow = true }
            case .fieldWrite:
                if java.checks.contains(.null) { result.mayThrow = true }
                result.writesHeap = true
                result.escapes.formUnion(from(java.operands[1]))
            case .staticWrite:
                result.writesHeap = true
                result.escapes.formUnion(from(java.operands[0]))
            case .arrayWrite:
                result.mayThrow = true
                result.writesHeap = true
                result.escapes.formUnion(from(java.operands[2]))
            case .arrayRead, .division:
                result.mayThrow = true
            case .arrayLength:
                if java.checks.contains(.null) { result.mayThrow = true }
            case .allocation:
                result.allocates = true
            case .arrayAllocation:
                result.allocates = true
                result.mayThrow = true
            case .typeCheck:
                // `instanceof` leaves an int and throws nothing.
                if java.result?.type == .ptr { result.mayThrow = true }
            case .monitorEnter:
                result.writesHeap = true
                result.mayThrow = true
                result.locks.formUnion(from(java.operands[0]))
            case .monitorExit:
                result.writesHeap = true
                result.mayThrow = true
            case .throw:
                result.mayThrow = true
                result.escapes.formUnion(from(java.operands[0]))
            case .constantObject:
                result.mayThrow = true
            case .staticRead, .floatingPoint:
                break
            }
        }
        if case .return(let value?) = block.terminator { result.returns.formUnion(from(value)) }
    }
    return result
}
