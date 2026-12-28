/// Removes the phis that always bring one value, and those that nothing reads.
/// The builder makes one for everything a block can read.
func simplifyPhis(_ function: inout Function) {
    var replacements: [Value: Value] = [:]
    func resolve(_ value: Value) -> Value {
        var value = value
        while let next = replacements[value] { value = next }
        return value
    }
    var changed = true
    while changed {
        changed = false
        for block in function.blocks {
            for phi in block.phis where replacements[phi.result] == nil {
                let others = Set(phi.incoming.map { resolve($0.value) }).subtracting([phi.result])
                if others.count == 1 {
                    replacements[phi.result] = others.first!
                    changed = true
                }
            }
        }
    }

    var phis: [Value: Phi] = [:]
    for block in function.blocks {
        for phi in block.phis where replacements[phi.result] == nil { phis[phi.result] = phi }
    }
    var live: Set<Value> = []
    var waiting: [Value] = []
    func use(_ value: Value) {
        let value = resolve(value)
        if live.insert(value).inserted { waiting.append(value) }
    }
    for index in function.blocks.indices {
        for position in function.blocks[index].operations.indices {
            function.blocks[index].operations[position].mapOperands {
                use($0)
                return resolve($0)
            }
        }
        function.blocks[index].terminator.mapOperands {
            use($0)
            return resolve($0)
        }
    }
    while let value = waiting.popLast() {
        for incoming in phis[value]?.incoming ?? [] { use(incoming.value) }
    }
    for index in function.blocks.indices {
        function.blocks[index].phis = function.blocks[index].phis.compactMap { phi in
            guard replacements[phi.result] == nil, live.contains(phi.result) else { return nil }
            var phi = phi
            for edge in phi.incoming.indices { phi.incoming[edge].value = resolve(phi.incoming[edge].value) }
            return phi
        }
    }
}

extension Operation {
    mutating func mapOperands(_ map: (Value) -> Value) {
        switch self {
        case .binary(let op, let left, let right, let result):
            self = .binary(op, map(left), map(right), result: result)
        case .convert(let conversion, let value, let result):
            self = .convert(conversion, map(value), result: result)
        case .compareLong(let left, let right, let result):
            self = .compareLong(map(left), map(right), result: result)
        case .java(var operation):
            operation.operands = operation.operands.map(map)
            self = .java(operation)
        }
    }
}

extension Terminator {
    mutating func mapOperands(_ map: (Value) -> Value) {
        switch self {
        case .branch(var comparison, let then, let otherwise):
            comparison.left = map(comparison.left)
            comparison.right = map(comparison.right)
            self = .branch(comparison, then: then, else: otherwise)
        case .select(let value, let cases, let otherwise):
            self = .select(map(value), cases: cases, otherwise: otherwise)
        case .return(let value?): self = .return(map(value))
        case .jump, .return, .thrown: break
        }
    }
}
