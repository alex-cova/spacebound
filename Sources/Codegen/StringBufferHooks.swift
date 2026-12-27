import Foundation
import Analysis
import ClassFile

let stringBufferClass = "java/lang/StringBuffer"
private let stringBuilderClass = "java/lang/StringBuilder"

/// A `StringBuffer` is a `StringBuilder` of another class whose methods hold
/// its monitor, so its calls compile as the builder's.
func builderDescriptor(_ descriptor: String) -> String {
    if descriptor == "(L\(stringBufferClass);)I" {
        return "(L\(stringBuilderClass);)I"
    }
    return descriptor.replacingOccurrences(of: "(L\(stringBufferClass);)", with: "(Ljava/lang/CharSequence;)")
        .replacingOccurrences(of: stringBufferClass, with: stringBuilderClass)
}

func isStringBufferIntrinsic(name: String, descriptor: String, isStatic: Bool) -> Bool {
    isIntrinsic(
            owner: stringBuilderClass, name: name, descriptor: builderDescriptor(descriptor), isStatic: isStatic)
}

extension MethodEmitter {
    mutating func emitStringBufferCall(
        insn: Instruction, name: String, descriptor: String, parsed: ParsedMethodDescriptor, depth: inout Int
    ) throws {
        if name != "<init>" {
            let holder = depth - parsed.parameters.count - 1
            guard holder >= 0 else { throw fail("operand stack underflow", at: insn.offset) }
            let bits = fresh("%sbo")
            emit("  \(bits) = load i64, ptr \(slot(holder))")
            let receiver = try emitNullCheck(
                bits, offset: insn.offset, message: invokeNullMessage(at: insn.offset))
            emit("  call void @spacebound_monitor_enter(ptr \(receiver))")
            heldBuilderLock = receiver
        }
        let translated = builderDescriptor(descriptor)
        try emitIntrinsic(
            insn: insn, owner: stringBuilderClass, name: name, descriptor: translated,
            parsed: parseMethodDescriptor(translated), depth: &depth)
        if let lock = heldBuilderLock {
            emit("  call void @spacebound_monitor_exit(ptr \(lock))")
            heldBuilderLock = nil
        }
    }
}
