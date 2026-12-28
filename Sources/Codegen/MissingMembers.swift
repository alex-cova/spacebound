import Analysis
import ClassFile

/// The Java name of a type, as the JVM writes it in linkage errors.
func externalTypeName(_ descriptor: Substring) -> String {
    let element = descriptor.drop { $0 == "[" }
    let name: String
    switch element.first {
    case "B": name = "byte"
    case "C": name = "char"
    case "D": name = "double"
    case "F": name = "float"
    case "I": name = "int"
    case "J": name = "long"
    case "S": name = "short"
    case "V": name = "void"
    case "Z": name = "boolean"
    default: name = element.dropFirst().dropLast().replacingOccurrences(of: "/", with: ".")
    }
    return name + String(repeating: "[]", count: descriptor.count - element.count)
}

/// `'int shop.Library.removed(java.lang.String, long)'`
func externalMethodName(owner: String, name: String, descriptor: String) -> String {
    let result = descriptor[descriptor.index(after: descriptor.lastIndex(of: ")")!)...]
    let parameters = (splitRawDescriptor(descriptor)?.params ?? []).map { externalTypeName($0[...]) }.joined(separator: ", ")
    return "'\(externalTypeName(result)) \(owner.replacingOccurrences(of: "/", with: ".")).\(name)(\(parameters))'"
}

extension MethodEmitter {
    /// Whether a member that is not in `owner` or above it is an error of the
    /// program: one library uses what another version of a second one had.
    func lacksMembers(_ owner: String) -> Bool {
        guard context.missingClasses.permitsMissingMethods, !isPlatformClassName(owner), context.hierarchy.isLoaded(owner)
        else { return false }
        let chain = context.hierarchy.superclassChain(of: owner)
        return chain.last == "java/lang/Object" && chain.dropLast().allSatisfy { !isPlatformClassName($0) }
    }

    mutating func emitMissingField(
        insn: Instruction, owner: String, name: String, descriptor: String, depth: inout Int
    ) throws {
        if insn.opcode == .putstatic || insn.opcode == .putfield { _ = try popSlot(depth: &depth) }
        if insn.opcode == .getfield || insn.opcode == .putfield { _ = try popSlot(depth: &depth) }
        let message = "Class \(owner.replacingOccurrences(of: "/", with: ".")) does not have member field "
            + "'\(externalTypeName(descriptor[...])) \(name)'"
        emitThrow("java/lang/NoSuchFieldError", message, at: insn.offset)
        if insn.opcode == .getstatic || insn.opcode == .getfield { pushPtr("null", depth: &depth) }
    }

    /// Throws an exception of the runtime and ends the path.
    mutating func emitThrow(_ exception: String, _ message: String?, at offset: Int) {
        let (label, length) = stringConstant(exception, prefix: ".exc")
        let text = message.map { message in
            let (label, length) = stringConstant(message, prefix: ".msg")
            return constPtr(label, length)
        }
        emit("  call void @spacebound_throw_builtin(ptr \(constPtr(label, length)), ptr \(text ?? "null"))")
        emitPendingCheck(at: offset, noreturn: true)
    }
}
