import Analysis
import ClassFile

/// Which methods a subclass overrides, for the calls that need no table.
///
/// The whole program is known when it is compiled. A call of a method that no
/// class below the type of its receiver overrides can only reach that method.
struct OverrideIndex: Sendable {
    /// A class and a signature, as numbers: some class below the first
    /// declares the second.
    private var overridden = Set<UInt64>()
    private var classNumbers: [String: UInt64] = [:]
    private var signatureNumbers: [String: UInt64] = [:]

    /// `isCompiled` leaves out methods that the program doesn't have, because
    /// it makes no object that would run them. An abstract method counts: it
    /// takes the place of the one above it.
    init(hierarchy: ClassHierarchy, isCompiled: (String, MethodInfo) -> Bool) {
        for (name, file) in hierarchy.classes where file.accessFlags & 0x0200 == 0 {
            var above: [UInt64] = []
            var current = file.superClass
            while let superName = current, superName != "java/lang/Object", above.count < 256 {
                above.append(number(ofClass: superName))
                current = hierarchy.classes[superName]?.superClass
            }
            if above.isEmpty { continue }
            for method in file.methods
            where method.accessFlags & 0x000A == 0 && method.name != "<init>" && method.name != "<clinit>"
                && (method.code == nil || isCompiled(name, method))
            {
                let signature = number(ofSignature: "\(method.name)\n\(method.descriptor)")
                for owner in above { overridden.insert(owner << 32 | signature) }
            }
        }
    }

    private mutating func number(ofClass name: String) -> UInt64 {
        if let known = classNumbers[name] { return known }
        let next = UInt64(classNumbers.count)
        classNumbers[name] = next
        return next
    }

    private mutating func number(ofSignature signature: String) -> UInt64 {
        if let known = signatureNumbers[signature] { return known }
        let next = UInt64(signatureNumbers.count)
        signatureNumbers[signature] = next
        return next
    }

    func isOverridden(below owner: String, name: String, descriptor: String) -> Bool {
        guard let owner = classNumbers[owner], let signature = signatureNumbers["\(name)\n\(descriptor)"] else {
            return false
        }
        return overridden.contains(owner << 32 | signature)
    }
}

/// Classes of the JDK that the runtime has objects of without a table. A
/// class that extends one of them, and is not in the list, has a table.
let runtimeObjectClasses: Set<String> = [
    "java/lang/Object", "java/lang/Cloneable", "java/io/Serializable", "java/lang/String",
    "java/lang/StringBuilder", "java/lang/StringBuffer", "java/lang/AbstractStringBuilder", "java/lang/Thread",
    "java/lang/ThreadGroup", "java/lang/StackWalker", "java/util/Optional", "java/lang/Number", "java/lang/Integer",
    "java/lang/Long", "java/lang/Byte", "java/lang/Short", "java/lang/Character", "java/lang/Float",
    "java/lang/Double", "java/lang/Boolean", "java/lang/Class", "java/lang/Void", "java/util/List", "java/util/Set",
    "java/util/Map", "java/util/logging/Level", "java/util/logging/Logger", "java/util/Locale", "java/lang/Enum",
    "java/util/Locale$Category", "java/util/concurrent/TimeUnit", "java/time/format/FormatStyle", "java/time/temporal/ChronoUnit",
    "java/lang/Runtime", "java/lang/ClassLoader", "java/security/SecureClassLoader",
    "java/lang/Module", "java/lang/ModuleLayer", "java/lang/module/ModuleFinder", "java/lang/module/Configuration",
    "java/lang/module/ModuleReference", "java/lang/module/ModuleDescriptor", "java/lang/module/ResolvedModule",
    "java/io/PrintStream", "java/io/FilterOutputStream", "java/io/OutputStream", "java/io/InputStream",
    "java/net/ServerSocket", "java/net/Socket", "java/net/SocketAddress", "java/net/InetSocketAddress",
    "java/lang/invoke/VarHandle",
]

/// Whether an object of the class, or of one below it, can come from the
/// runtime and have no table.
func canHaveRuntimeObjects(_ name: String, hierarchy: ClassHierarchy) -> Bool {
    guard isPlatformClassName(name) else { return false }
    if hierarchy.classes[name] == nil || hierarchy.isInterface(name) || runtimeObjectClasses.contains(name) {
        return true
    }
    // The runtime makes the exceptions that it throws, atomics and the objects
    // of reflection.
    return name.hasSuffix("Exception") || name.hasSuffix("Error") || name == "java/lang/Throwable"
        || name.hasPrefix("java/util/concurrent/atomic/") || name.hasPrefix("java/lang/reflect/")
        || name.hasPrefix("java/lang/StackWalker") || name.hasPrefix("java/lang/invoke/")
        || name.contains("ClassLoader") || name.hasPrefix("java/lang/module/")
}

extension CodegenContext {
    /// The class whose method every call of `name` on a value of type `owner`
    /// reaches, if there is only one. `cls` declares the method that the call
    /// names.
    func onlyTarget(owner: String, declaredBy cls: String, method: MethodInfo) -> Bool {
        guard let overrides, method.code != nil, method.accessFlags & 0x0408 == 0,
            compiledMethods?.contains(MethodRef(className: cls, name: method.name, descriptor: method.descriptor)) == true,
            hierarchy.classes[owner] != nil, !hierarchy.isInterface(owner), !hierarchy.isInterface(cls),
            !canHaveRuntimeObjects(owner, hierarchy: hierarchy), !canHaveRuntimeObjects(cls, hierarchy: hierarchy),
            !isThrowableBody(owner: cls, name: method.name, descriptor: method.descriptor)
        else { return false }
        return !overrides.isOverridden(below: owner, name: method.name, descriptor: method.descriptor)
    }

    /// Whether the module of `owner` has the functions that calls of its
    /// methods go through: `dispatchFunctions`. A precompiled library is
    /// without them, and so is the class that nothing loads.
    func hasDispatchFunctions(_ owner: String, name: String, descriptor: String) -> Bool {
        guard overrides != nil, libs.isEmpty, let file = hierarchy.classes[owner],
            needsDispatchFunction(owner)
        else { return false }
        return file.methods.contains {
            $0.name == name && $0.descriptor == descriptor && isDispatched($0)
        }
    }

    /// Whether a call on a value of this type has more to do than to read the
    /// table: the object can be a proxy, or one of the runtime.
    func needsDispatchFunction(_ owner: String) -> Bool {
        hierarchy.classes[owner] == nil || hierarchy.isInterface(owner) || canHaveRuntimeObjects(owner, hierarchy: hierarchy)
    }

    /// Whether a value of this type can be a dynamic proxy, as every
    /// annotation is. A library doesn't know whether the program that uses it
    /// makes others.
    func canBeProxy(_ owner: String) -> Bool {
        guard let file = hierarchy.classes[owner] else { return true }
        return file.accessFlags & 0x0200 != 0
            && (makesProxies || overrides == nil || file.accessFlags & 0x2000 != 0
                || owner == "java/lang/annotation/Annotation")
    }

    /// Whether the module of `owner` defines the `ProxyCall` of the method.
    func definesProxyCall(_ owner: String, name: String, descriptor: String) -> Bool {
        canBeProxy(owner) && hasDispatchFunctions(owner, name: name, descriptor: descriptor)
            && vtableIndex(ofMethodIn: owner, name: name, descriptor: descriptor) != nil
    }

    private func isDispatched(_ method: MethodInfo) -> Bool {
        method.accessFlags & 0x000A == 0 && method.name != "<init>" && method.name != "<clinit>"
    }

    /// The functions that calls of the methods of a class go through, for the
    /// module of that class.
    func dispatchFunctions(of file: ClassFile, constant: (String) -> String) -> [String] {
        guard overrides != nil, libs.isEmpty, needsDispatchFunction(file.thisClass) else { return [] }
        var out: [String] = []
        for method in file.methods where isDispatched(method) {
            guard let slot = vtableIndex(ofMethodIn: file.thisClass, name: method.name, descriptor: method.descriptor)
            else { continue }
            if canBeProxy(file.thisClass) {
                out.append(ProxyCall(
                    owner: file.thisClass, name: method.name, descriptor: method.descriptor, linkage: "",
                    declaredExceptions: proxyDeclaredExceptions(
                        owner: file.thisClass, name: method.name, descriptor: method.descriptor)).definition)
            }
            out += dispatchFunction(
                owner: file.thisClass, name: method.name, descriptor: method.descriptor, slot: slot,
                linkage: "", constant: constant)
        }
        return out
    }

    /// A function that calls a method on a receiver of any kind: a proxy asks
    /// its handler, an object of the runtime has a function of its own, and
    /// others have the method in the table of their class. It passes its
    /// arguments on as they are and leaves no trace of itself.
    func dispatchFunction(
        owner: String, name: String, descriptor: String, slot: Int, linkage: String, constant: (String) -> String
    ) -> [String] {
        let (kinds, returned) = splitRawDescriptor(descriptor) ?? ([], "V")
        let result = reflectSlotLLVMType(returned) ?? "ptr"
        let types = ["ptr"] + kinds.map { reflectSlotLLVMType($0) ?? "ptr" }
        let arguments = types.enumerated().map { "\($1) %a\($0)" }.joined(separator: ", ")
        func tail(_ function: String) -> [String] {
            result == "void"
                ? ["  musttail call void \(function)(\(arguments))", "  ret void"]
                : ["  %\(function.dropFirst()).r = musttail call \(result) \(function)(\(arguments))",
                    "  ret \(result) %\(function.dropFirst()).r"]
        }
        var out: [String] = []
        out.append("define \(linkage)\(result) @\(dispatchSymbol(owner: owner, name: name, descriptor: descriptor))(\(arguments)) nounwind {")
        out.append("  %class = load ptr, ptr %a0")
        if canBeProxy(owner) {
            out += [
                "  %superfield = getelementptr %spacebound_class_t, ptr %class, i32 0, i32 2",
                "  %super = load ptr, ptr %superfield",
                "  %isproxy = icmp eq ptr %super, @spacebound_DynamicProxy_class",
                "  br i1 %isproxy, label %proxy, label %object",
                "proxy:",
            ]
            out += tail("@" + proxySymbol(owner: owner, name: name, descriptor: descriptor))
            out.append("object:")
        }
        out += [
            "  %tablefield = getelementptr %spacebound_class_t, ptr %class, i32 0, i32 3",
            "  %table = load ptr, ptr %tablefield",
        ]
        if canHaveRuntimeObjects(owner, hierarchy: hierarchy) {
            out += [
                "  %none = icmp eq ptr %table, null",
                "  br i1 %none, label %runtime, label %compiled",
                "runtime:",
            ]
            if let builtin = builtinReceiverFunction(name: name, descriptor: descriptor) {
                if name == "run" { out.append("  store i32 \(slot), ptr @spacebound_slot_run") }
                out += tail("@" + builtin)
            } else {
                out += [
                    "  call void @spacebound_trap_builtin_call(ptr %a0, ptr \(constant("\(owner).\(name)")))",
                    "  unreachable",
                ]
            }
            out.append("compiled:")
        }
        out += [
            "  %entry = getelementptr ptr, ptr %table, i32 \(slot)",
            "  %method = load ptr, ptr %entry",
        ]
        out += tail("%method")
        out.append("}")
        return LineTable.inlinable(out)
    }
}

func dispatchSymbol(owner: String, name: String, descriptor: String) -> String {
    "sb_vc_" + mangleMethod(className: owner, name: name, descriptor: descriptor)
}
