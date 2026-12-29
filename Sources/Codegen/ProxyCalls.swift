import Analysis
import ClassFile

/// The function that calls a method of an interface on a dynamic proxy. It
/// takes the arguments of the method, as the code of a class would, and gives
/// them to the handler of the proxy.
struct ProxyCall {
    let symbol: String
    /// Its code, the same in every module that has it.
    let definition: String

    init(owner: String, name: String, descriptor: String, linkage: String = "linkonce_odr ") {
        let symbol = proxySymbol(owner: owner, name: name, descriptor: descriptor)
        self.symbol = symbol
        let (kinds, returned) = splitRawDescriptor(descriptor) ?? ([], "V")
        var lines: [String] = []
        func text(_ part: String, _ value: String) -> String {
            let bytes = Array(value.utf8) + [0]
            lines.append(
                "@\(symbol).\(part) = private unnamed_addr constant [\(bytes.count) x i8] c\"\(llvmEscape(bytes))\"")
            return "ptr @\(symbol).\(part)"
        }
        let method = [text("owner", owner), text("name", name), text("descriptor", descriptor)]
        let result = reflectSlotLLVMType(returned) ?? "ptr"
        // A handler answers with an object, which has to be what the method
        // returns.
        let type = returned.hasPrefix("L") ? String(returned.dropFirst().dropLast()) : returned
        let expected = result == "ptr" && type != "java/lang/Object" ? text("type", type) : nil

        let parameters = ["ptr %self"] + kinds.enumerated().map { "\(reflectSlotLLVMType($1) ?? "ptr") %a\($0)" }
        lines.append("define \(linkage)\(result) @\(symbol)(\(parameters.joined(separator: ", "))) \(LineTable.caller) {")
        lines.append("  %args = call ptr @spacebound_new_objarray(ptr @spacebound_Object_class, i32 \(kinds.count))")
        for (i, kind) in kinds.enumerated() {
            var value = "%a\(i)"
            if let box = reflectBoxCall(kind: kind.first ?? "L", value: value) {
                lines.append("  %b\(i) = \(box)")
                value = "%b\(i)"
            }
            lines.append("  %s\(i) = getelementptr i8, ptr %args, i64 \(16 + 8 * i)")
            lines.append("  store ptr \(value), ptr %s\(i)")
        }
        lines.append("  %r = call ptr @spacebound_proxy_invoke(ptr %self, \(method.joined(separator: ", ")), ptr %args)")
        switch result {
        case "void":
            lines.append("  ret void")
        case "ptr":
            if let expected {
                lines.append("  %c = call ptr @spacebound_proxy_result(ptr %r, \(expected))")
                lines.append("  ret ptr %c")
            } else {
                lines.append("  ret ptr %r")
            }
        default:
            let kind = returned.utf8.first ?? 0
            lines.append("  %p = call i64 @spacebound_proxy_primitive(ptr %r, i32 \(kind))")
            if result == "i32" { lines.append("  %n = trunc i64 %p to i32") }
            lines.append("  ret \(result) \(result == "i32" ? "%n" : "%p")")
        }
        lines.append("}")
        definition = LineTable.inlinable(lines).joined(separator: "\n")
    }
}

func proxySymbol(owner: String, name: String, descriptor: String) -> String {
    "sb_px_" + mangleMethod(className: owner, name: name, descriptor: descriptor)
}

/// The table that lets the runtime call the methods of a JDK interface on a
/// proxy, for example those of a `Runnable` that a thread runs. Entries are
/// the number of a method in a vtable and its `ProxyCall`.
func proxyCallTable(of classFile: ClassFile, context: CodegenContext) -> (symbol: String, count: Int, definitions: [String])? {
    let callback = context.callbackInterfaces.contains(classFile.thisClass)
    guard context.makesProxies || callback,
        classFile.accessFlags & 0x2200 == 0x0200,
        callback || (isPlatformClassName(classFile.thisClass) && context.isReflected(classFile.thisClass))
    else { return nil }
    var entries: [String] = []
    var definitions: [String] = []
    for method in classFile.methods where method.accessFlags & 0x000A == 0 && method.name != "<clinit>" {
        guard let slot = vtableIndex(of: method.name, descriptor: method.descriptor, in: context) else { continue }
        // A default method has its own body; a proxy's slot calls it directly
        // instead of going through the handler.
        let ref = MethodRef(className: classFile.thisClass, name: method.name, descriptor: method.descriptor)
        if method.accessFlags & 0x0400 == 0, method.code != nil,
            context.compiledMethods?.contains(ref) ?? true
        {
            entries.append("{ i64, ptr } { i64 \(slot), ptr @\(mangleMethod(className: classFile.thisClass, name: method.name, descriptor: method.descriptor)) }")
            continue
        }
        let call = ProxyCall(owner: classFile.thisClass, name: method.name, descriptor: method.descriptor)
        if !context.definesProxyCall(classFile.thisClass, name: method.name, descriptor: method.descriptor) {
            definitions.append(call.definition)
        }
        entries.append("{ i64, ptr } { i64 \(slot), ptr @\(call.symbol) }")
    }
    guard !entries.isEmpty else { return nil }
    let symbol = "sb_pxt_" + mangleComponent(classFile.thisClass)
    definitions.append(
        "@\(symbol) = private constant [\(entries.count) x { i64, ptr }] [\(entries.joined(separator: ", "))]")
    return (symbol, entries.count, definitions)
}
