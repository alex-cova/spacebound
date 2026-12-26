import Analysis
import ClassFile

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
        if !isStatic {
            let receiver = fresh("%recv")
            emit("  \(receiver) = load i64, ptr \(slot(depth - parsed.parameters.count))")
            _ = try emitNullCheck(receiver, offset: insn.offset, message: invokeNullMessage(at: insn.offset))
        }
        try emitDirectCall(
            insn: insn, definingClass: definer, name: name, descriptor: added.descriptor, parsed: parsed,
            isStatic: true, depth: &depth)
        return true
    }
}
