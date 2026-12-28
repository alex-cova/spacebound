import Foundation

/// Before Java 5 a class file had no class literals. `List.class` compiled to
/// a call of a method that the compiler added, `class$("java.util.List")`. As
/// a literal, the class is one that the program names.
func withClassLiterals(_ methods: [MethodInfo], thisClass: String, pool: ConstantPool) throws -> (
    methods: [MethodInfo], pool: ConstantPool
)? {
    guard methods.contains(where: { $0.name == "class$" }) else { return nil }
    var builder = PoolBuilder(pool)
    var isChanged = false
    let result = try methods.map { method -> MethodInfo in
        guard let code = method.code else { return method }
        var bytes = code.code
        for (load, call) in zip(code.instructions, code.instructions.dropFirst()) {
            guard load.opcode == .ldc || load.opcode == .ldcW, call.opcode == .invokestatic,
                case .constantPool(let text) = load.operand, case .constantPool(let reference) = call.operand,
                case .string(let content)? = try? pool.entry(at: text, source: thisClass),
                case .methodref(let owner, let nameAndType)? = try? pool.entry(at: reference, source: thisClass),
                try pool.className(at: owner, source: thisClass) == thisClass,
                try pool.nameAndType(at: nameAndType, source: thisClass)
                    == ("class$", "(Ljava/lang/String;)Ljava/lang/Class;")
            else { continue }
            let name = try pool.utf8(at: content, source: thisClass).replacingOccurrences(of: ".", with: "/")
            let literal = builder.add(class: name)
            let end = call.offset + 3
            var replacement: [UInt8] = [0x13, UInt8(literal >> 8), UInt8(literal & 0xFF)]
            replacement += [UInt8](repeating: 0, count: end - load.offset - 3)
            bytes.replaceSubrange(load.offset..<end, with: replacement)
        }
        guard bytes != code.code else { return method }
        isChanged = true
        return MethodInfo(
            accessFlags: method.accessFlags, name: method.name, descriptor: method.descriptor,
            attributes: method.attributes,
            code: CodeAttribute(
                maxStack: code.maxStack, maxLocals: code.maxLocals, code: bytes,
                instructions: try disassemble(bytes, source: thisClass), exceptionTable: code.exceptionTable,
                attributes: code.attributes, lineNumbers: code.lineNumbers))
    }
    return isChanged ? (result, builder.build()) : nil
}
