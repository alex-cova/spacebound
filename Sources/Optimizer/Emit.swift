/// The LLVM text of a function. `linkage` is empty or ends in a space.
public func emitLLVM(_ function: Function, symbol: String, linkage: String = "") -> String {
    let parameters = function.parameters.map { "\($0.type.rawValue) \(text($0))" }
        .joined(separator: ", ")
    var lines = [
        "define \(linkage)\(function.returns?.rawValue ?? "void") @\(symbol)(\(parameters)) nounwind {",
        "entry:",
        "  br label %L\(function.blocks.first?.id ?? 0)",
    ]
    for block in function.blocks {
        lines.append("L\(block.id):")
        for phi in block.phis {
            let incoming = phi.incoming.map { "[ \(text($0.value)), %L\($0.from) ]" }.joined(separator: ", ")
            lines.append("  \(text(phi.result)) = phi \(phi.result.type.rawValue) \(incoming)")
        }
        for instruction in block.instructions {
            switch instruction {
            case .binary(let op, let left, let right, let result):
                lines.append("  \(text(result)) = \(op.rawValue) \(left.type.rawValue) \(text(left)), \(text(right))")
            case .convert(let conversion, let value, let result):
                let op = conversion == .signExtend ? "sext" : "trunc"
                lines.append("  \(text(result)) = \(op) \(value.type.rawValue) \(text(value)) to \(result.type.rawValue)")
            case .compareLong(let left, let right, let result):
                let name = text(result)
                lines += [
                    "  \(name).gt = icmp sgt i64 \(text(left)), \(text(right))",
                    "  \(name).lt = icmp slt i64 \(text(left)), \(text(right))",
                    "  \(name).g = zext i1 \(name).gt to i32",
                    "  \(name).l = zext i1 \(name).lt to i32",
                    "  \(name) = sub i32 \(name).g, \(name).l",
                ]
            }
        }
        switch block.terminator {
        case .jump(let target):
            lines.append("  br label %L\(target)")
        case .branch(let comparison, let then, let otherwise):
            lines += [
                "  %c\(block.id) = icmp \(comparison.predicate.rawValue) \(comparison.left.type.rawValue) "
                    + "\(text(comparison.left)), \(text(comparison.right))",
                "  br i1 %c\(block.id), label %L\(then), label %L\(otherwise)",
            ]
        case .return(let value):
            lines.append(value.map { "  ret \($0.type.rawValue) \(text($0))" } ?? "  ret void")
        }
    }
    lines.append("}")
    return lines.joined(separator: "\n")
}

private func text(_ value: Value) -> String {
    switch value {
    case .constant(let number, _): "\(number)"
    case .null: "null"
    case .parameter(let name, _): "%\(name)"
    case .result(let number, _): "%v\(number)"
    }
}
