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
        emitCoverage(kind: "runtime", owner: owner, name: name, descriptor: descriptor)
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

extension ModuleGen {
    /// The body of a method that another one replaces, for calls through the
    /// table of the class and through reflection: it passes them on.
    mutating func replacementBody(of method: MethodInfo) throws -> String? {
        let owner = classFile.thisClass
        let isStatic = method.accessFlags & 0x0008 != 0
        guard isReplacedMethod(owner: owner, name: method.name),
            let added = addedMethod(
                caller: owner, owner: owner, name: method.name, descriptor: method.descriptor, isStatic: isStatic),
            case .found = context.hierarchy.method(
                in: added.className, name: added.name, descriptor: added.descriptor, kind: .static)
        else { return nil }
        let parsed = try parseMethodDescriptor(method.descriptor)
        let target = mangleMethod(className: added.className, name: added.name, descriptor: added.descriptor)
        let addedParsed = try parseMethodDescriptor(added.descriptor)
        declares.insert(llvmDeclare(
            mangled: target, returns: parsed.returns, params: addedParsed.parameters, isStatic: true))
        let arguments = llvmParamList(parsed.parameters, isStatic: isStatic)
        var lines = [
            llvmDeclare(
                mangled: mangleMethod(className: owner, name: method.name, descriptor: method.descriptor),
                returns: parsed.returns, params: parsed.parameters, isStatic: isStatic
            ).replacingOccurrences(of: "declare ", with: "define ") + " nounwind {"
        ]
        if let initialized = initGuardClass(for: added.className, context: context) {
            declares.insert("declare void @\(mangleGuard(className: initialized))()")
            lines.append("  call void @\(mangleGuard(className: initialized))()")
        }
        let result = llvmReturn(parsed.returns)
        if parsed.returns == nil {
            lines += ["  call void @\(target)(\(arguments))", "  ret void", "}"]
        } else {
            lines += ["  %r = call \(result) @\(target)(\(arguments))", "  ret \(result) %r", "}"]
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// The name in a line that declares a function or begins one.
func functionName(_ line: String) -> String {
    line.split(separator: "@", maxSplits: 1).last?.split(separator: "(").first.map(String.init) ?? ""
}

/// Whether the table of a class of the JDK needs a function for this native
/// method. A direct call becomes one of a runtime function where it stands, but
/// a call through a superclass or an interface goes through the table.
func needsNativeCaller(_ method: MethodInfo, of owner: String) -> Bool {
    method.accessFlags & 0x0100 != 0 && method.accessFlags & 0x000A == 0 && isPlatformClassName(owner)
        && owner != "java/lang/Object" && owner != threadOwner
}

extension ModuleGen {
    private func nativeCaller(of method: MethodInfo, in owner: String) -> String {
        let caller = CallClass.method(calling: method, of: owner)
        return mangleMethod(className: CallClass.prefix + owner, name: caller.name, descriptor: caller.descriptor)
    }

    /// The function for a native method in a table.
    mutating func nativeCallerReference(to method: MethodInfo, of owner: String) -> String {
        let function = nativeCaller(of: method, in: owner)
        if owner != classFile.thisClass, let parsed = try? parseMethodDescriptor(method.descriptor) {
            declares.insert(llvmDeclare(
                mangled: function, returns: parsed.returns, params: parsed.parameters, isStatic: false))
        }
        return "@" + function
    }

    /// Those functions for this class. They are weak, because the program can
    /// have a whole `CallClass` for reflection.
    mutating func nativeCallers(
        fieldGlobals: inout [String: String], stringStaticInits: inout [(global: String, value: [UInt8])]
    ) -> [String] {
        let owner = classFile.thisClass
        return classFile.methods.filter { needsNativeCaller($0, of: owner) }.compactMap { method in
            guard let parsed = try? parseMethodDescriptor(method.descriptor) else { return nil }
            var globals: [String: String] = [:]
            var added = declares
            if let calls = try? CallClass.make(calling: [method], reading: [], of: classFile),
                let caller = calls.methods.first,
                let analysis = try? analyzeMethod(calls, caller, hierarchy: context.hierarchy),
                var emitter = try? MethodEmitter(
                    classFile: calls, method: caller, analysis: analysis, context: context, source: source),
                let body = try? emitter.run(
                    declares: &added, fieldGlobals: &globals, stringConstants: &stringConstants,
                    stringStaticInits: &stringStaticInits)
            {
                declares = added
                globals[mangleClassMeta(className: owner)] = nil
                fieldGlobals.merge(globals) { known, _ in known }
                return body.replacingOccurrences(of: "define ", with: "define weak ")
            }
            let (label, length) = stringConstant("\(owner).\(method.name)", prefix: ".unjdk")
            let result = llvmReturn(parsed.returns)
            return llvmDeclare(
                mangled: nativeCaller(of: method, in: owner), returns: parsed.returns, params: parsed.parameters,
                isStatic: false
            ).replacingOccurrences(of: "declare ", with: "define weak ") + " nounwind" + """
                 {
                  call void @spacebound_trap_unimplemented_jdk(ptr \(constPtr(label, length)))
                  ret \(parsed.returns == nil ? "void" : "\(result) zeroinitializer")
                }

                """
        }
    }
}

/// The types in a method descriptor as Java writes them, the result last.
func javaTypes(in descriptor: String) -> [String] {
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
