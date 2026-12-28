import Analysis
import ClassFile

/// Runtime functions for `System`, `Runtime` and the narrow number classes.
func systemFunction(owner: String, name: String, descriptor: String) -> String? {
    switch (owner, name, descriptor) {
    case ("java/lang/System", "exit", _): return "spacebound_system_exit"
    case ("java/lang/System", "setOut", _): return "spacebound_system_set_out"
    case ("java/lang/System", "setErr", _): return "spacebound_system_set_err"
    case ("java/lang/System", "clearProperty", _): return "spacebound_system_clear_property"
    case ("java/lang/Runtime", "exit", _): return "spacebound_runtime_exit"
    case ("java/lang/Runtime", "halt", _): return "spacebound_runtime_halt"
    case ("java/lang/Runtime", "removeShutdownHook", _): return "spacebound_runtime_remove_hook"
    case ("java/lang/Byte", "decode", _): return "spacebound_byte_decode"
    case ("java/lang/Short", "decode", _): return "spacebound_short_decode"
    case ("java/lang/Byte", "valueOf", "(Ljava/lang/String;)Ljava/lang/Byte;"): return "spacebound_byte_of_text"
    case ("java/lang/Short", "valueOf", "(Ljava/lang/String;)Ljava/lang/Short;"): return "spacebound_short_of_text"
    // The same difference of two numbers.
    case ("java/lang/Short", "compare", _): return "spacebound_byte_compare"
    case ("java/lang/Byte", "intValue", _), ("java/lang/Short", "intValue", _): return "spacebound_small_int_value"
    case ("java/lang/Short", "toString", "(S)Ljava/lang/String;"), ("java/lang/Byte", "toString", "(B)Ljava/lang/String;"):
        return "spacebound_small_int_text"
    case ("java/lang/Double", "toString", "()Ljava/lang/String;"), ("java/lang/Float", "toString", "()Ljava/lang/String;"),
        ("java/lang/Short", "toString", "()Ljava/lang/String;"), ("java/lang/Byte", "toString", "()Ljava/lang/String;"):
        return "spacebound_box_text"
    default: return nil
    }
}

func isSystemMap(owner: String, name: String, descriptor: String) -> Bool {
    owner == "java/lang/System" && ["getProperties", "getenv"].contains(name) && descriptor.hasPrefix("()")
}

extension MethodEmitter {
    /// The linker's name of a method in the image, declared in this module.
    mutating func declareMethod(_ method: MethodRef, isStatic: Bool) throws -> String {
        let parsed = try parseMethodDescriptor(method.descriptor)
        let function = mangleMethod(className: method.className, name: method.name, descriptor: method.descriptor)
        if method.className != classFile.thisClass {
            declares.insert(llvmDeclare(
                mangled: function, returns: parsed.returns, params: parsed.parameters, isStatic: isStatic))
        }
        return function
    }

    /// `new` with a constructor call. Arguments have their LLVM types.
    mutating func emitJavaNew(_ constructor: MethodRef, _ arguments: [String], offset: Int) throws -> String {
        let cls = constructor.className
        let function = try declareMethod(constructor, isStatic: false)
        let layout = try instanceLayout(of: cls, hierarchy: context.hierarchy, context: methodContext)
        let meta = mangleClassMeta(className: cls)
        if cls != classFile.thisClass { fieldGlobals[meta] = "@\(meta) = external global %spacebound_class_t" }
        try emitGuard(for: cls, at: offset)
        let object = fresh("%jo")
        if extendsThread(cls, hierarchy: context.hierarchy) {
            declares.insert("declare ptr @spacebound_thread_new(ptr, i64)")
            emit("  \(object) = call ptr @spacebound_thread_new(ptr @\(meta), i64 \(layout.size))")
        } else {
            emit("  \(object) = call ptr @spacebound_alloc(i64 \(layout.size))")
            emit("  store ptr @\(meta), ptr \(object)")
        }
        emit("  call void @\(function)(\((["ptr \(object)"] + arguments).joined(separator: ", ")))")
        return object
    }

    /// A call that returns an object.
    mutating func emitJavaCall(
        _ method: MethodRef, isStatic: Bool, _ arguments: [String], offset: Int
    ) throws -> String {
        let function = try declareMethod(method, isStatic: isStatic)
        // As for the same call in bytecode.
        if !isStatic || staticCallInitializes(method.className) {
            try emitGuard(for: method.className, at: offset)
        }
        let result = fresh("%jo")
        emit("  \(result) = call ptr @\(function)(\(arguments.joined(separator: ", ")))")
        return result
    }

    /// See `systemMapMethods`.
    mutating func emitSystemMap(isEnvironment: Bool, depth: inout Int, offset: Int) throws {
        let methods = systemMapMethods(isEnvironment: isEnvironment)
        syncLine(at: offset)
        let result: String
        if isEnvironment {
            declares.insert("declare ptr @spacebound_system_environment(ptr, ptr)")
            let map = try emitJavaNew(methods[0], [], offset: offset)
            let put = try declareMethod(methods[1], isStatic: false)
            emit("  call ptr @spacebound_system_environment(ptr \(map), ptr @\(put))")
            result = try emitJavaCall(methods[2], isStatic: true, ["ptr \(map)"], offset: offset)
        } else {
            declares.insert("declare ptr @spacebound_system_properties(ptr, ptr, ptr, ptr)")
            let fresh = try emitJavaNew(methods[0], [], offset: offset)
            let functions = try methods.dropFirst().map { "ptr @\(try declareMethod($0, isStatic: false))" }
            let properties = self.fresh("%sm")
            emit(
                "  \(properties) = call ptr @spacebound_system_properties(ptr \(fresh), \(functions.joined(separator: ", ")))")
            result = properties
        }
        pushPtr(result, depth: &depth)
        emitPendingCheck(at: offset)
    }
}
