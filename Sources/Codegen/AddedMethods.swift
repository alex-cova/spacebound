import Analysis
import ClassFile
import Foundation

extension MethodEmitter {
    /// Calls the Java method that stands in for one that the runtime does not
    /// have; see `addedMethod`. Answers whether there is one.
    mutating func emitAddedMethod(
        insn: Instruction, owner: String, name: String, descriptor: String, depth: inout Int
    ) throws -> Bool {
        let isStatic = insn.opcode == .invokestatic
        guard let added = addedMethod(
            caller: classFile.thisClass, owner: owner, name: name, descriptor: descriptor, isStatic: isStatic),
            case .found(let definer, _) = context.hierarchy.method(
                in: added.className, name: name, descriptor: added.descriptor, kind: .static)
        else { return false }
        let parsed = try parseMethodDescriptor(added.descriptor)
        if !isStatic, !ignoresReceiver(owner: owner) {
            let receiver = fresh("%recv")
            emit("  \(receiver) = load i64, ptr \(slot(depth - parsed.parameters.count))")
            _ = try emitNullCheck(receiver, offset: insn.offset, message: invokeNullMessage(at: insn.offset))
        }
        try emitDirectCall(
            insn: insn, definingClass: definer, name: name, descriptor: added.descriptor, parsed: parsed,
            isStatic: true, depth: &depth)
        return true
    }

    /// A native method of the program. A native image loads no libraries, so a
    /// call throws what the JVM does when no library has the method.
    mutating func emitMissingNative(
        owner: String, name: String, descriptor: String, parsed: ParsedMethodDescriptor, isStatic: Bool,
        depth: inout Int, offset: Int
    ) throws {
        for _ in 0..<(parsed.parameters.count + (isStatic ? 0 : 1)) { _ = try popSlot(depth: &depth) }
        let types = javaTypes(in: descriptor)
        let signature = "'\(types.last ?? "void") \(owner.replacingOccurrences(of: "/", with: ".")).\(name)("
            + types.dropLast().joined(separator: ", ") + ")'"
        let (label, length) = stringConstant(signature, prefix: ".native")
        syncLine(at: offset)
        declares.insert("declare void @spacebound_throw_missing_native(ptr)")
        emit("  call void @spacebound_throw_missing_native(ptr \(constPtr(label, length)))")
        if parsed.returns != nil {
            emit("  store i64 0, ptr \(slot(depth))")
            depth += 1
        }
        emitPendingCheck(at: offset)
    }
}

/// The types in a method descriptor as Java writes them, the result last.
private func javaTypes(in descriptor: String) -> [String] {
    let basic: [Character: String] = [
        "B": "byte", "C": "char", "D": "double", "F": "float", "I": "int", "J": "long", "S": "short", "V": "void",
        "Z": "boolean",
    ]
    var types: [String] = []
    var rest = descriptor[...]
    var dimensions = 0
    while let first = rest.popFirst() {
        var type: String
        switch first {
        case "(", ")": continue
        case "[":
            dimensions += 1
            continue
        case "L":
            type = rest.prefix { $0 != ";" }.replacingOccurrences(of: "/", with: ".")
            rest = rest.drop { $0 != ";" }.dropFirst()
        default: type = basic[first] ?? String(first)
        }
        type += String(repeating: "[]", count: dimensions)
        dimensions = 0
        types.append(type)
    }
    return types
}
