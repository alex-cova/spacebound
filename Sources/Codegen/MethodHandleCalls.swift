import Analysis
import ClassFile

let methodHandleOwner = "java/lang/invoke/MethodHandle"

/// The methods of `MethodHandle` whose calls have any type.
func isMethodHandleCall(owner: String, name: String) -> Bool {
    owner == methodHandleOwner && (name == "invokeExact" || name == "invoke")
}

/// The function that calls a method handle with arguments of one type. It
/// gives them to `MethodHandle.link` in an array, as objects.
private struct MethodHandleCall {
    let symbol: String
    /// Its code, the same in every module that has it.
    let definition: String

    init(descriptor: String, kinds: [String], returned: String) {
        let symbol = "sb_mh_" + mangleMethod(className: methodHandleOwner, name: "invoke", descriptor: descriptor)
        self.symbol = symbol
        let text = Array(descriptor.utf8) + [0]
        let link = mangleMethod(
            className: methodHandleLink.className, name: methodHandleLink.name, descriptor: methodHandleLink.descriptor)
        let result = reflectSlotLLVMType(returned) ?? "ptr"
        let parameters =
            ["ptr %handle", "ptr %caller", "i32 %exact"]
            + kinds.enumerated().map { "\(reflectSlotLLVMType($1) ?? "ptr") %a\($0)" }
        var lines = [
            "@\(symbol).type = private unnamed_addr constant [\(text.count) x i8] c\"\(llvmEscape(text))\"",
            "define linkonce_odr \(result) @\(symbol)(\(parameters.joined(separator: ", "))) nounwind {",
            "  %args = call ptr @spacebound_new_objarray(ptr @spacebound_Object_class, i32 \(kinds.count))",
        ]
        for (i, kind) in kinds.enumerated() {
            var value = "%a\(i)"
            if let box = reflectBoxCall(kind: kind.first ?? "L", value: value) {
                lines.append("  %b\(i) = \(box)")
                value = "%b\(i)"
            }
            lines.append("  %s\(i) = getelementptr i8, ptr %args, i64 \(16 + 8 * i)")
            lines.append("  store ptr \(value), ptr %s\(i)")
        }
        lines.append("  %type = call ptr @spacebound_new_string(ptr @\(symbol).type, i32 \(text.count - 1))")
        lines.append(
            "  %r = call ptr @\(link)(ptr %handle, ptr %args, ptr %type, ptr %caller, i32 %exact)")
        switch result {
        case "void": lines.append("  ret void")
        case "ptr": lines.append("  ret ptr %r")
        default:
            lines.append("  %p = call i64 @spacebound_proxy_primitive(ptr %r, i32 \(returned.utf8.first ?? 0))")
            if result == "i32" { lines.append("  %n = trunc i64 %p to i32") }
            lines.append("  ret \(result) \(result == "i32" ? "%n" : "%p")")
        }
        lines.append("}")
        definition = lines.joined(separator: "\n")
    }
}

extension MethodEmitter {
    /// See `isMethodHandleCall`.
    mutating func emitMethodHandleCall(
        name: String, descriptor: String, parsed: ParsedMethodDescriptor, depth: inout Int, offset: Int
    ) throws {
        guard let (kinds, returned) = splitRawDescriptor(descriptor),
            let caller = try emitClassToken(classFile.thisClass)
        else {
            throw UnsupportedDiagnostic(
                context: methodContext, offset: offset, message: "internal error: call of a method handle")
        }
        let call = MethodHandleCall(descriptor: descriptor, kinds: kinds, returned: returned)
        declares.insert(call.definition)
        declares.insert(llvmDeclare(
            mangled: mangleMethod(
                className: methodHandleLink.className, name: methodHandleLink.name, descriptor: methodHandleLink.descriptor),
            returns: .object("java/lang/Object"),
            params: [
                .object(methodHandleOwner), .array(.object("java/lang/Object"), dimensions: 1), .object("java/lang/String"),
                .object("java/lang/Class"), .int,
            ], isStatic: true))
        var values: [String] = []
        for kind in kinds.reversed() {
            let type = MemoryType(kind)
            values.insert("\(type.computed) \(try popMemoryValue(type, depth: &depth))", at: 0)
        }
        let handle = try popReceiverNonNull(depth: &depth, offset: offset)
        syncLine(at: offset)
        let arguments = (["ptr \(handle)", "ptr \(caller)", "i32 \(name == "invokeExact" ? 1 : 0)"] + values)
            .joined(separator: ", ")
        if returned == "V" {
            emit("  call void @\(call.symbol)(\(arguments))")
        } else {
            let type = MemoryType(returned)
            let result = fresh("%mhr")
            emit("  \(result) = call \(type.computed) @\(call.symbol)(\(arguments))")
            pushMemoryValue(result, type, depth: &depth)
        }
        emitPendingCheck(at: offset)
    }
}
