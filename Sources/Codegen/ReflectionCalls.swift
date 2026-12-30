import Analysis
import ClassFile

/// What `Method.invoke` and `Constructor.newInstance` reach in a class. The
/// runtime calls all methods with one function (`sb_reflect_call.h`), so the
/// module only has to say where they are.
struct ReflectCalls {
    struct Method {
        /// The code of the method itself, if there is any.
        var function: String?
        /// Its place in the table of the class, or one of these.
        var slot = Method.notCalled
        /// What calls it on an object that has no table.
        var dispatch: String?

        /// `REFLECT_CALLED_DIRECTLY` and `REFLECT_NOT_CALLED`.
        static let calledDirectly = -1
        static let notCalled = -2
    }

    /// For each method of the class that isn't a constructor.
    var methods: [Method] = []
    /// `REFLECT_CALLS_METHODS`, `REFLECT_CALLS_CTORS` and `REFLECT_THREAD`.
    var flags = 0
    var guardSymbol: String?

    var hasDispatch: Bool { methods.contains { $0.dispatch != nil } }
}

extension ModuleGen {
    /// Whether reflection can call a member of this class.
    private var isCalledByReflection: Bool {
        guard keepsReflectionTables else { return false }
        guard context.isReflected(classFile.thisClass) || context.expressionClasses.contains(classFile.thisClass)
            || isRecordClassFile, !MemberClass.contains(classFile.thisClass)
        else { return false }
        return classFile.methods.contains { $0.name != "<clinit>" }
    }

    /// Finds the functions for `reflectCalls`, and declares them. `emitted`
    /// has the methods with a body in this module. A module without any has no
    /// use for constructors.
    mutating func prepareReflectCalls(
        emitted: Set<String>, hasBodies: Bool, fieldGlobals: inout [String: String]
    ) {
        if let table = proxyCallTable(of: classFile, context: context) { declares.formUnion(table.definitions) }
        guard isCalledByReflection else { return }
        let rows = classFile.reflectedMethods
        let methods = rows.filter { $0.name != "<init>" }
        for method in methods {
            reflectCalls.methods.append(reflectCall(of: method, emitted: emitted, fieldGlobals: &fieldGlobals))
        }
        if !methods.isEmpty { reflectCalls.flags |= 1 }
        if hasBodies, context.isReflected(classFile.thisClass) || isRecordClassFile, rows.count > methods.count {
            reflectCalls.flags |= 2
            if extendsThread(classFile.thisClass, hierarchy: context.hierarchy) { reflectCalls.flags |= 4 }
        }
        if reflectCalls.flags & 2 != 0 || methods.contains(where: { $0.accessFlags & 0x0008 != 0 }),
            let owner = initGuardClass(for: classFile.thisClass, context: context)
        {
            reflectCalls.guardSymbol = mangleGuard(className: owner)
            if owner != classFile.thisClass { declares.insert("declare void @\(mangleGuard(className: owner))()") }
        }
    }

    private mutating func reflectCall(
        of method: MethodInfo, emitted: Set<String>, fieldGlobals: inout [String: String]
    ) -> ReflectCalls.Method {
        let cls = classFile.thisClass
        // For a class that only expressions reach, those are the ones they name.
        guard context.isReflected(cls) || context.expressionMethods.contains(method.name) else { return .init() }
        // A method that the runtime implements, if expressions may call it.
        let caller = CallClass.method(calling: method, of: cls)
        let callClass = CallClass.prefix + cls
        if context.compiledMethods?.contains(
            MethodRef(className: callClass, name: caller.name, descriptor: caller.descriptor)) == true,
            let parsed = try? parseMethodDescriptor(caller.descriptor)
        {
            let mangled = mangleMethod(className: callClass, name: caller.name, descriptor: caller.descriptor)
            declares.insert(llvmDeclare(
                mangled: mangled, returns: parsed.returns, params: parsed.parameters, isStatic: true))
            return .init(function: mangled, slot: ReflectCalls.Method.calledDirectly)
        }
        let mangled = mangleMethod(className: cls, name: method.name, descriptor: method.descriptor)
        let function = emitted.contains(mangled) ? mangled : nil
        // Static, private and final methods.
        if function != nil, method.accessFlags & 0x001A != 0 {
            return .init(function: function, slot: ReflectCalls.Method.calledDirectly)
        }
        guard method.accessFlags & 0x0008 == 0,
            let slot = context.vtableIndex(ofMethodIn: cls, name: method.name, descriptor: method.descriptor)
        else { return .init(function: function) }
        var call = ReflectCalls.Method(function: function, slot: slot)
        if context.needsDispatchFunction(cls) {
            let symbol = dispatchSymbol(owner: cls, name: method.name, descriptor: method.descriptor)
            call.dispatch = symbol
            if !context.hasDispatchFunctions(cls, name: method.name, descriptor: method.descriptor),
                fieldGlobals[symbol] == nil
            {
                fieldGlobals[symbol] = context.dispatchFunction(
                    owner: cls, name: method.name, descriptor: method.descriptor, slot: slot, linkage: "linkonce_odr "
                ) { text in
                    let (label, length) = stringConstant(text, prefix: ".bic")
                    return constPtr(label, length)
                }.joined(separator: "\n")
                if context.canBeProxy(cls) {
                    declares.insert(ProxyCall(
                        owner: cls, name: method.name, descriptor: method.descriptor,
                        declaredExceptions: context.proxyDeclaredExceptions(
                            owner: cls, name: method.name, descriptor: method.descriptor)).definition)
                }
            }
        }
        return call
    }
}
