import ClassFile

public let threadOwner = "java/lang/Thread"

/// A symbolic reference to one method.
public struct MethodRef: Hashable, Sendable {
    public let className: String
    public let name: String
    public let descriptor: String
    private let cachedHash: Int

    public init(className: String, name: String, descriptor: String) {
        self.className = className
        self.name = name
        self.descriptor = descriptor
        var hasher = Hasher()
        hasher.combine(className)
        hasher.combine(name)
        hasher.combine(descriptor)
        cachedHash = hasher.finalize()
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(cachedHash)
    }

    public static func == (lhs: MethodRef, rhs: MethodRef) -> Bool {
        lhs.className == rhs.className && lhs.name == rhs.name && lhs.descriptor == rhs.descriptor
    }
}

/// A resolved method: either found in a loaded class or external
/// (signature known from the reference itself).
public enum ResolvedMethod: Sendable {
    case found(definingClass: String, method: MethodInfo)
    case external(MethodRef)
}

/// A resolved field: either found in a loaded class or external
/// (type known from the descriptor itself).
public enum ResolvedField: Sendable {
    case found(definingClass: String, field: FieldInfo)
    case external(owner: String, name: String, type: JvmType, isStatic: Bool)
}

public enum InvokeKind: Hashable, Sendable {
    case `static`
    case special
    case virtual
    case interface
}

/// Loaded classes plus resolution over them. Anything not loaded is
/// external (the JDK, unloaded libraries): assignability through an
/// external class degrades to identity-or-Object, which stays sound.
public struct ClassHierarchy: Sendable {
    public private(set) var classes: [String: ClassFile]

    public init(classes: [String: ClassFile] = [:]) {
        self.classes = classes
    }

    public mutating func add(_ classFile: ClassFile) {
        classes[classFile.thisClass] = classFile
    }

    public func isLoaded(_ name: String) -> Bool {
        classes[name] != nil
    }

    public func superclassName(of name: String) -> String? {
        classes[name]?.superClass
    }

    public func isInterface(_ name: String) -> Bool {
        guard let classFile = classes[name] else { return false }
        return classFile.accessFlags & 0x0200 != 0
    }

    public func directInterfaces(of name: String) -> [String] {
        classes[name]?.interfaces ?? []
    }

    /// The interfaces that the initialization of a class initializes after the
    /// superclass: those that declare a method with a body, superinterfaces
    /// first (JVMS 5.5). An interface initializes none.
    public func initializedInterfaces(of name: String) -> [String] {
        guard let classFile = classes[name], classFile.accessFlags & 0x0200 == 0 else { return [] }
        var seen = Set<String>()
        var out: [String] = []
        func visit(_ interface: String) {
            guard seen.insert(interface).inserted, let file = classes[interface] else { return }
            file.interfaces.forEach(visit)
            if file.methods.contains(where: { $0.accessFlags & 0x0408 == 0 }) { out.append(interface) }
        }
        classFile.interfaces.forEach(visit)
        return out
    }

    /// Superclass chain, nearest first, ending at the first unloaded class.
    /// The chain always contains `name` itself.
    public func superclassChain(of name: String) -> [String] {
        var chain = [name]
        var current = name
        while let superName = classes[current]?.superClass {
            chain.append(superName)
            current = superName
        }
        return chain
    }

    /// `java/lang/Thread` for a method that a class extending it inherits from
    /// there, else the class itself. A call names the receiver's class, but the
    /// runtime has the methods of `Thread`.
    /// So it is for the traces of `java/lang/Throwable`.
    public func threadMethodOwner(_ owner: String, name: String, descriptor: String, kind: InvokeKind) -> String {
        if isTraceMethod(name: name, descriptor: descriptor), owner != throwableOwner {
            switch method(in: owner, name: name, descriptor: descriptor, kind: kind) {
            case .found(let definer, _): return definer == throwableOwner ? throwableOwner : owner
            // An exception of the runtime.
            case .external: return throwableOwner
            }
        }
        guard superclassChain(of: owner).dropFirst().contains(threadOwner),
            case .found(threadOwner, _) = method(in: owner, name: name, descriptor: descriptor, kind: kind)
        else { return owner }
        return threadOwner
    }

    /// Transitive closure of implemented interfaces (loaded classes only).
    public func allInterfaces(of name: String) -> Set<String> {
        Set(orderedInterfaces(of: name))
    }

    /// `allInterfaces`, in an order that is the same in every run.
    public func orderedInterfaces(of name: String) -> [String] {
        var seen = Set<String>()
        var order: [String] = []
        var work = directInterfaces(of: name)
        if let classFile = classes[name], let superName = classFile.superClass {
            work.append(superName)
        }
        while let next = work.popLast() {
            guard seen.insert(next).inserted else { continue }
            order.append(next)
            work += directInterfaces(of: next)
            if let superName = classes[next]?.superClass {
                work.append(superName)
            }
        }
        return order
    }

    /// Whether a value of type `from` may go where `to` is expected. Like the
    /// JVM's verifier, this accepts any object for an interface: two branches
    /// can merge to `Object` although both implement it, and calls check the
    /// receiver.
    func verifies(from: JvmType, to: JvmType) -> Bool {
        if case .object(let target) = to, isInterface(target) {
            switch from {
            case .object, .array, .null: return true
            default: return false
            }
        }
        return isAssignable(from: from, to: to)
    }

    /// Whether a type may stand for a more precise one that a join lost: the
    /// verifier does not read `StackMapTable`, and joins two types that have
    /// no common class that is loaded to `Object`.
    func isWidened(_ type: JvmType) -> Bool {
        type == .object("java/lang/Object")
    }

    public func isAssignable(from: JvmType, to: JvmType) -> Bool {
        if from == to { return true }
        switch (from, to) {
        case (.null, .object), (.null, .array):
            return true
        case (.object(let a), .object(let b)):
            return isClassAssignable(from: a, to: b)
        case (.array, .object(let b)):
            // Arrays implement Cloneable and Serializable.
            return b == "java/lang/Object" || b == "java/lang/Cloneable"
                || b == "java/io/Serializable"
        case (.array(let ea, let da), .array(let eb, let db)):
            if da == db {
                // int[] is not Object[]. Primitive components stay invariant.
                return isAssignable(from: ea, to: eb)
            }
            // int[][] is an Object[]: each element is an int[], which is an Object.
            // A shallower array is not a deeper one.
            if da > db {
                return isAssignable(from: .array(ea, dimensions: da - db), to: eb)
            }
            return false
        default:
            return false
        }
    }

    func isClassAssignable(from: String, to: String) -> Bool {
        if from == to { return true }
        if to == "java/lang/Object" { return true }
        let ancestors = [from] + orderedInterfaces(of: from)
        if ancestors.contains(to) { return true }
        // An unloaded class may have any superclass, and so may a loaded one
        // that extends it: assume assignable. javac already checked the
        // source; this verifier must not reject what it cannot disprove, and
        // codegen treats all reference types uniformly (opaque pointers with
        // explicit conversions), so leniency cannot miscompile.
        if !isLoaded(to) { return true }
        // An interface that is not loaded cannot make a class extend another.
        let unknown = isInterface(to) ? ancestors : superclassChain(of: from)
        return unknown.contains { $0 != "java/lang/Object" && !isLoaded($0) }
    }

    public func method(
        in className: String, name: String, descriptor: String, kind: InvokeKind
    ) -> ResolvedMethod {
        let ref = MethodRef(className: className, name: name, descriptor: descriptor)
        switch kind {
        case .static:
            if let found = findInChain(className, name: name, descriptor: descriptor) {
                return .found(definingClass: found.0, method: found.1)
            }
            return .external(ref)
        case .special:
            // invokespecial of an interface method (a default invoked as
            // super) is not on the superclass chain. The owner names the
            // interface; the body may live on a superinterface.
            if let found = findInChain(className, name: name, descriptor: descriptor) {
                return .found(definingClass: found.0, method: found.1)
            }
            if let found = maximallySpecificInterfaceMethod(
                of: className, name: name, descriptor: descriptor)
            {
                return .found(definingClass: found.0, method: found.1)
            }
            return .external(ref)
        case .virtual:
            if let found = findVirtual(className, name: name, descriptor: descriptor) {
                return .found(definingClass: found.0, method: found.1)
            }
            return .external(ref)
        case .interface:
            if let found = findInterfaceMethod(className, name: name, descriptor: descriptor) {
                return .found(definingClass: found.0, method: found.1)
            }
            return .external(ref)
        }
    }

    public func field(
        in className: String, name: String, descriptor: String, isStatic: Bool
    ) -> ResolvedField {
        var current: String? = className
        while let cls = current, let classFile = classes[cls] {
            if let field = classFile.fields.first(where: {
                $0.name == name && $0.descriptor == descriptor
                    && ($0.accessFlags & 0x0008 != 0) == isStatic
            }) {
                return .found(definingClass: cls, field: field)
            }
            // Constants can hide in interfaces, and in the ones they extend.
            var interfaces = classFile.interfaces
            var next = 0
            while next < interfaces.count {
                let interface = interfaces[next]
                next += 1
                guard let file = classes[interface] else { continue }
                if let field = file.fields.first(where: { $0.name == name && $0.descriptor == descriptor }) {
                    return .found(definingClass: interface, field: field)
                }
                interfaces += file.interfaces.filter { !interfaces.contains($0) }
            }
            current = classFile.superClass
        }
        let type = (try? parseFieldDescriptor(descriptor)) ?? .null
        return .external(owner: className, name: name, type: type, isStatic: isStatic)
    }

    func findInChain(_ className: String, name: String, descriptor: String) -> (String, MethodInfo)? {
        var current: String? = className
        while let cls = current, let classFile = classes[cls] {
            if let method = classFile.methods.first(where: { $0.name == name && $0.descriptor == descriptor }) {
                return (cls, method)
            }
            current = classFile.superClass
        }
        return nil
    }

    func findVirtual(_ className: String, name: String, descriptor: String) -> (String, MethodInfo)? {
        if let found = findInChain(className, name: name, descriptor: descriptor) {
            return found
        }
        return maximallySpecificInterfaceMethod(
            of: className, name: name, descriptor: descriptor)
    }

    /// The unique maximally specific instance method declared on a
    /// superinterface of `start`. A single non-abstract method wins over
    /// abstract siblings. Two non-abstract methods are ambiguous.
    public func maximallySpecificInterfaceMethod(
        of start: String, name: String, descriptor: String
    ) -> (String, MethodInfo)? {
        var candidates: [(String, MethodInfo)] = []
        for iface in allInterfaces(of: start) {
            guard isInterface(iface), let file = classes[iface] else { continue }
            if let method = file.methods.first(where: {
                $0.name == name && $0.descriptor == descriptor
                    && $0.accessFlags & 0x0008 == 0
                    && $0.accessFlags & 0x0002 == 0
            }) {
                candidates.append((iface, method))
            }
        }
        let maximal = candidates.filter { candidate in
            !candidates.contains { other in
                other.0 != candidate.0 && allInterfaces(of: other.0).contains(candidate.0)
            }
        }
        let concrete = maximal.filter { $0.1.accessFlags & 0x0400 == 0 }
        if concrete.count == 1 { return concrete[0] }
        if concrete.isEmpty, maximal.count == 1 { return maximal[0] }
        return nil
    }

    /// The method that `invokeinterface` names, by section 5.4.3.4 of the JVM specification. Superinterfaces
    /// can have a private or a static method of the same name, which does not count.
    func findInterfaceMethod(_ interface: String, name: String, descriptor: String) -> (String, MethodInfo)? {
        if let own = classes[interface]?.methods.first(where: { $0.name == name && $0.descriptor == descriptor }) {
            return (interface, own)
        }
        // Public Object methods are callable through interfaces.
        if let found = findInChain("java/lang/Object", name: name, descriptor: descriptor),
            found.1.accessFlags & 0x0009 == 0x0001
        {
            return found
        }
        if let found = maximallySpecificInterfaceMethod(of: interface, name: name, descriptor: descriptor) {
            return found
        }
        for iface in orderedInterfaces(of: interface) {
            if let method = classes[iface]?.methods.first(where: {
                $0.name == name && $0.descriptor == descriptor && $0.accessFlags & 0x000A == 0
            }) {
                return (iface, method)
            }
        }
        return nil
    }
}

extension ClassHierarchy {
    /// Least upper bound for a control-flow join. Throws
    /// `UnsupportedDiagnostic` when the types cannot merge.
    public func join(
        _ a: JvmType, _ b: JvmType, context: MethodContext, offset: Int
    ) throws -> JvmType {
        if a == b { return a }
        switch (a, b) {
        case (.null, let other), (let other, .null):
            guard other.isReference else {
                throw joinError(a, b, context: context, offset: offset)
            }
            return other
        case (.array(let ea, let da), .array(let eb, let db)):
            if da == db, ea.isReference, eb.isReference {
                return .array(try join(ea, eb, context: context, offset: offset), dimensions: da)
            }
            // JVMS §4.10.1.2: an `Object[][]` and an `Object[]` are both an
            // `Object[]`, and an `int[][]` and a `long[][]` are too.
            let (element, dimensions) = da < db ? (ea, da) : (eb, db)
            if element.isReference {
                let isShared = isAssignable(from: .array(.int, dimensions: 1), to: element)
                return .array(isShared ? element : .object("java/lang/Object"), dimensions: dimensions)
            }
            return dimensions > 1
                ? .array(.object("java/lang/Object"), dimensions: dimensions - 1) : .object("java/lang/Object")
        default:
            break
        }
        guard a.isReference && b.isReference else {
            throw joinError(a, b, context: context, offset: offset)
        }
        let forward = isAssignable(from: a, to: b)
        let backward = isAssignable(from: b, to: a)
        // Both directions hold. Loaded class hierarchies are exact, so
        // mutual assignability of distinct loaded types cannot happen:
        // at least one side is unknown, and falling back to `Object`
        // would discard the known side (e.g. a `Type`/`Class` merge reads
        // `Type` on the JVM, but `Object` then fails a later `putfield`
        // into a `Type` field). When exactly one side is loaded, return
        // it: the known side wins in either predecessor order, so the
        // join stays order-independent and convergent, and downstream
        // checks against the unloaded side stay lenient. Both unknown
        // stays `Object` (picking a side there would flip-flop).
        if forward, !backward { return b }
        if backward, !forward { return a }
        if forward {
            let aKnown = isLoaded(typeName(a))
            let bKnown = isLoaded(typeName(b))
            if aKnown, !bKnown { return a }
            if bKnown, !aKnown { return b }
            return .object("java/lang/Object")
        }
        // Nearest common superclass of `a` that `b` also fits.
        for candidate in superclassChain(of: typeName(a)) {
            if isClassAssignable(from: typeName(b), to: candidate) {
                return .object(candidate)
            }
        }
        for candidate in superclassChain(of: typeName(b)) {
            if isClassAssignable(from: typeName(a), to: candidate) {
                return .object(candidate)
            }
        }
        return .object("java/lang/Object")
    }

    func typeName(_ type: JvmType) -> String {
        switch type {
        case .object(let name): return name
        case .array: return "java/lang/Object"
        default: return ""
        }
    }

    func joinError(
        _ a: JvmType, _ b: JvmType, context: MethodContext, offset: Int
    ) -> UnsupportedDiagnostic {
        UnsupportedDiagnostic(
            context: context, offset: offset,
            message: "incompatible types at control-flow join: \(a) vs \(b)")
    }
}

/// The concrete `finalize()V` override that instances of `name` run, if any.
/// `Object.finalize()` is the runtime's no-op and does not count.
public func finalizeOverride(of name: String, hierarchy: ClassHierarchy) -> MethodRef? {
    var current: String? = name
    while let cls = current {
        if cls == "java/lang/Object" { return nil }
        guard let file = hierarchy.classes[cls] else { return nil }
        if let method = file.methods.first(where: {
            $0.name == "finalize" && $0.descriptor == "()V"
        }) {
            guard method.accessFlags & 0x0008 == 0, method.accessFlags & 0x0002 == 0,
                method.accessFlags & 0x0400 == 0, method.accessFlags & 0x0100 == 0,
                method.code != nil
            else { return nil }
            return MethodRef(className: cls, name: "finalize", descriptor: "()V")
        }
        current = file.superClass
    }
    return nil
}

public let throwableOwner = "java/lang/Throwable"

/// `getStackTrace` and `setStackTrace`; see `ThrowableMethods`.
public func isTraceMethod(name: String, descriptor: String) -> Bool {
    name == "getStackTrace" && descriptor == "()[Ljava/lang/StackTraceElement;"
        || name == "setStackTrace" && descriptor == "([Ljava/lang/StackTraceElement;)V"
}
