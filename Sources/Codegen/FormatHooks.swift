import Analysis
import ClassFile

let formatterOwner = "java/util/Formatter"
let formatSpecifierOwner = "java/util/Formatter$FormatSpecifier"

/// `String.format` and `String.formatted` compile to what their bodies in
/// the JDK do: `new Formatter().format(...).toString()`. `String` itself is a
/// runtime class, so there is no body to compile.
func isStringFormat(owner: String, name: String) -> Bool {
    owner == "java/lang/String" && (name == "format" || name == "formatted")
}

/// The parts of the formatter that print dates and big numbers, for which
/// there is no runtime.
func isUnimplementedFormat(name: String, descriptor: String) -> Bool {
    switch name {
    case "printDateTime", "getDecimalFormatSymbols": return true
    case "print": return descriptor.contains("Ljava/math/")
    default: return false
    }
}

extension MethodEmitter {
    /// See `isStringFormat`. Reachability adds the same three calls.
    mutating func emitStringFormat(
        name: String, descriptor: String, depth: inout Int, offset: Int
    ) throws {
        guard let formatter = context.hierarchy.classes[formatterOwner] else {
            throw UnsupportedDiagnostic(
                context: methodContext, offset: offset, message: "String.\(name) is outside the Beta subset")
        }
        let hasLocale = descriptor.hasPrefix("(Ljava/util/Locale;")
        let arguments = try popRefSlot(depth: &depth)
        let format = name == "formatted"
            ? try popReceiverNonNull(depth: &depth, offset: offset) : try popRefSlot(depth: &depth)
        let locale = hasLocale ? try popRefSlot(depth: &depth) : nil

        let layout = try instanceLayout(
            of: formatterOwner, hierarchy: context.hierarchy, context: methodContext)
        let meta = mangleClassMeta(className: formatterOwner)
        let returnsFormatter = "(Ljava/lang/String;[Ljava/lang/Object;)Ljava/util/Formatter;"
        let formatDescriptor = hasLocale
            ? "(Ljava/util/Locale;" + returnsFormatter.dropFirst() : returnsFormatter
        let calls = [
            ("<init>", "()V"), ("format", formatDescriptor), ("toString", "()Ljava/lang/String;"),
        ]
        if formatter.thisClass != classFile.thisClass {
            fieldGlobals[meta] = "@\(meta) = external global %spacebound_class_t"
            for (name, descriptor) in calls {
                let parsed = try parseMethodDescriptor(descriptor)
                declares.insert(llvmDeclare(
                    mangled: mangleMethod(className: formatterOwner, name: name, descriptor: descriptor),
                    returns: parsed.returns, params: parsed.parameters, isStatic: false))
            }
        }
        let functions = calls.map { mangleMethod(className: formatterOwner, name: $0.0, descriptor: $0.1) }

        try emitGuard(for: formatterOwner, at: offset)
        syncLine(at: offset)
        let object = fresh("%fm")
        emit("  \(object) = call ptr @spacebound_alloc(i64 \(layout.size))")
        emit("  store ptr @\(meta), ptr \(object)")
        emit("  call void @\(functions[0])(ptr \(object))")
        emitPendingCheck(at: offset)
        let formatted = fresh("%fm")
        let operands = [object, locale, format, arguments].compactMap { $0 }.map { "ptr \($0)" }
        emit("  \(formatted) = call ptr @\(functions[1])(\(operands.joined(separator: ", ")))")
        emitPendingCheck(at: offset)
        let text = fresh("%fm")
        emit("  \(text) = call ptr @\(functions[2])(ptr \(formatted))")
        pushPtr(text, depth: &depth)
        emitPendingCheck(at: offset)
    }
}
