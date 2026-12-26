import Analysis
import ClassFile

/// The overridable methods of `Throwable`. The runtime keeps messages,
/// causes and traces beside the object, so its functions stand in for the
/// JDK's bodies: in the vtable of every exception class that does not
/// override the method, and behind `super` calls.
enum ThrowableMethod: CaseIterable {
    case getMessage, getLocalizedMessage, getCause, toString

    init?(name: String, descriptor: String) {
        guard let method = Self.allCases.first(where: { $0.name == name && $0.descriptor == descriptor })
        else { return nil }
        self = method
    }

    var name: String {
        switch self {
        case .getMessage: return "getMessage"
        case .getLocalizedMessage: return "getLocalizedMessage"
        case .getCause: return "getCause"
        case .toString: return "toString"
        }
    }

    var descriptor: String {
        self == .getCause ? "()Ljava/lang/Throwable;" : "()Ljava/lang/String;"
    }

    /// `Throwable`'s own version.
    var implementation: String {
        switch self {
        case .getMessage: return "spacebound_exception_get_message"
        case .getLocalizedMessage: return "spacebound_exception_get_localized_message"
        case .getCause: return "spacebound_exception_get_cause"
        case .toString: return "spacebound_exception_tostring"
        }
    }

    /// Calls the receiver's override, if it has one.
    var dispatcher: String {
        switch self {
        case .getMessage: return "spacebound_virtual_get_message"
        case .getLocalizedMessage: return "spacebound_virtual_get_localized_message"
        case .getCause: return "spacebound_virtual_get_cause"
        case .toString: return "spacebound_virtual_tostring"
        }
    }
}

/// Runtime function for a vtable slot that `Throwable` provides.
func throwableDefault(
    of className: String, name: String, descriptor: String, hierarchy: ClassHierarchy
) -> String? {
    let method = ThrowableMethod(name: name, descriptor: descriptor)
    let fills = isFillInStackTrace(name: name, descriptor: descriptor)
    guard method != nil || fills, isThrowableClass(className, hierarchy: hierarchy) else { return nil }
    return method?.implementation ?? "spacebound_throwable_fill"
}

private func isFillInStackTrace(name: String, descriptor: String) -> Bool {
    name == "fillInStackTrace" && descriptor == "()Ljava/lang/Throwable;"
}

/// True for a body of `Throwable` that `ThrowableMethod` replaces.
func isThrowableBody(owner: String, name: String, descriptor: String) -> Bool {
    owner == throwableOwner
        && (ThrowableMethod(name: name, descriptor: descriptor) != nil || isTraceMethod(name: name, descriptor: descriptor)
            || isFillInStackTrace(name: name, descriptor: descriptor))
}

/// The JDK class whose method runs in the runtime for any class inheriting it.
private func inheritedRuntimeBase(name: String, descriptor: String) -> String? {
    if let method = ThrowableMethod(name: name, descriptor: descriptor), method != .toString {
        return "java/lang/Throwable"
    }
    switch (name, descriptor) {
    case ("getSuppressed", "()[Ljava/lang/Throwable;"), ("addSuppressed", "(Ljava/lang/Throwable;)V"),
        ("printStackTrace", "()V"), ("printStackTrace", "(Ljava/io/PrintStream;)V"),
        ("printStackTrace", "(Ljava/io/PrintWriter;)V"),
        ("initCause", "(Ljava/lang/Throwable;)Ljava/lang/Throwable;"),
        ("fillInStackTrace", "()Ljava/lang/Throwable;"):
        return "java/lang/Throwable"
    case ("compareTo", "(Ljava/lang/Enum;)I"), ("getDeclaringClass", "()Ljava/lang/Class;"):
        return "java/lang/Enum"
    case ("clone", "()Ljava/lang/Object;"):
        return "java/lang/Object"
    default:
        return nil
    }
}

/// True for a method of `Throwable`, `Enum` or `Object` that runs in the runtime. Only
/// the declaring class counts, and the exceptions the runtime defines; see
/// `runtimeOwner` for the classes that inherit it.
func isInheritedRuntimeMethod(owner: String, name: String, descriptor: String) -> Bool {
    guard let base = inheritedRuntimeBase(name: name, descriptor: descriptor) else { return false }
    return owner == base || base == "java/lang/Throwable" && isIntrinsicException(owner)
}

/// The owner to look a call up under. A call names the receiver's class, so
/// one that ends at a method of `Throwable` or `Enum` is found under that
/// class. A class that declares a method with the same name keeps its own.
func runtimeOwner(
    owner: String, name: String, descriptor: String, isSpecial: Bool, hierarchy: ClassHierarchy
) -> String {
    // A class that extends `AtomicReference`, say, has its value in the same
    // place, so the runtime's functions work on it too.
    if !isRuntimeAtomic(owner), hierarchy.superclassChain(of: owner).contains(where: isRuntimeAtomic),
        case .found(let atomic, _) = hierarchy.method(
            in: owner, name: name, descriptor: descriptor, kind: isSpecial ? .special : .virtual),
        isRuntimeAtomic(atomic)
    {
        return atomic
    }
    let isToString = ThrowableMethod(name: name, descriptor: descriptor) == .toString
    guard let base = isToString ? "java/lang/Throwable" : inheritedRuntimeBase(name: name, descriptor: descriptor),
        owner != base
    else { return owner }
    switch hierarchy.method(
        in: owner, name: name, descriptor: descriptor, kind: isSpecial ? .special : .virtual)
    {
    case .found(let definingClass, _):
        let inherited = definingClass == base || base == "java/lang/Throwable" && isIntrinsicException(definingClass)
        return inherited ? base : owner
    case .external:
        // A runtime class or an array.
        if base == "java/lang/Object" { return owner }
        let inherits = base == "java/lang/Throwable"
            ? isThrowableClass(owner, hierarchy: hierarchy)
            : inheritsFromEnum(owner, hierarchy: hierarchy)
                || !hierarchy.isLoaded(owner) && owner != "java/lang/Class" && !owner.hasPrefix("java/lang/reflect/")
        return inherits ? base : owner
    }
}

extension MethodEmitter {
    /// `Throwable`'s own version for a `super` call, else the receiver's.
    mutating func emitThrowableCall(
        _ method: ThrowableMethod, insn: Instruction, depth: inout Int
    ) throws {
        syncLine(at: insn.offset)
        let receiver = try popReceiverNonNull(depth: &depth, offset: insn.offset)
        let function = insn.opcode == .invokespecial ? method.implementation : method.dispatcher
        let result = fresh("%thr")
        emit("  \(result) = call ptr @\(function)(ptr \(receiver))")
        pushPtr(result, depth: &depth)
        emitPendingCheck(at: insn.offset)
    }
}
