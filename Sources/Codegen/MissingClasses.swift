import Analysis
import ClassFile

/// Classes that no input, library, or JDK provides. Only builds that ask for
/// it carry this: their code compiles, and an instruction that resolves such
/// a class throws `NoClassDefFoundError` like the JVM. Every other build
/// reports the reference as a diagnostic.
public struct MissingClasses: Sendable {
    /// Class the JVM could not load, by the class whose use fails. Loaded
    /// classes appear here when a superclass or an interface is missing.
    private let causes: [String: String]
    private let isMissing: @Sendable (String) -> Bool
    /// Whether a call to a method that a loaded class does not have compiles
    /// to `NoSuchMethodError` at run time rather than a diagnostic. Optional
    /// framework branches can name methods of a newer library than the one in
    /// the inputs; the JVM resolves them only when it executes the call.
    public let permitsMissingMethods: Bool

    public static let none = MissingClasses()

    /// Where the classes that are asked about are noted.
    var reads: FactRecorder?

    var unrecorded: MissingClasses {
        var copy = self
        copy.reads = nil
        return copy
    }

    private init() {
        causes = [:]
        isMissing = { _ in false }
        permitsMissingMethods = false
    }

    /// `provided` answers for classes that exist but are not loaded, such as
    /// one the build rejected. Those keep their diagnostic. `platformMissing`
    /// names classes of optional JDK modules left out of the image.
    public init(
        hierarchy: ClassHierarchy, provided: @escaping @Sendable (String) -> Bool,
        platformMissing: @escaping @Sendable (String) -> Bool = { _ in false },
        permitsMissingMethods: Bool = false
    ) {
        self.permitsMissingMethods = permitsMissingMethods
        let isMissing: @Sendable (String) -> Bool = { name in
            !hierarchy.isLoaded(name) && !provided(name)
                && (!isPlatformClassName(name) || platformMissing(name))
        }
        var causes: [String: String] = [:]
        var visited = Set<String>()
        // The JVM loads the superclass first, then the interfaces in order.
        func cause(of name: String) -> String? {
            guard let file = hierarchy.classes[name] else {
                return isMissing(name) ? name : nil
            }
            guard visited.insert(name).inserted else { return causes[name] }
            for parent in (file.superClass.map { [$0] } ?? []) + file.interfaces {
                if let found = cause(of: parent) {
                    causes[name] = found
                    return found
                }
            }
            return nil
        }
        for name in hierarchy.classes.all.keys { _ = cause(of: name) }
        self.causes = causes
        self.isMissing = isMissing
    }

    /// The class named by the `NoClassDefFoundError` that loading `name`
    /// throws, or nil when it loads. An array of a missing class is reported
    /// under its own name, like `[Lorg/optional/Widget;`.
    public func cause(ofLoading name: String) -> String? {
        var element = name[...]
        if element.hasPrefix("[") {
            element = element.drop { $0 == "[" }
            guard element.hasPrefix("L"), element.hasSuffix(";") else { return nil }
            element = element.dropFirst().dropLast()
        }
        let binary = String(element)
        reads?.note(.type(binary))
        return causes[binary] ?? (isMissing(binary) ? name : nil)
    }

    /// First failure among the classes a descriptor names, in order.
    func cause(ofDescriptor descriptor: String) -> String? {
        for part in descriptor.split(separator: ";") {
            guard let start = part.firstIndex(of: "L") else { continue }
            let brackets = part[..<start].reversed().prefix { $0 == "[" }
            let name = brackets.isEmpty
                ? String(part[part.index(after: start)...])
                : String(brackets) + part[start...] + ";"
            if let found = cause(ofLoading: name) {
                return found
            }
        }
        return nil
    }
}

extension MethodEmitter {
    /// Lower an instruction whose class reference cannot be resolved to the
    /// error the JVM throws there. Returns false when it resolves.
    mutating func emitMissingClass(insn: Instruction, depth: inout Int) throws -> Bool {
        let missing = context.missingClasses
        var pops = 0
        var pushes = 0
        var cause: String?
        // `checkcast` and `instanceof` do not resolve the class for null.
        var nullPasses = false

        switch (insn.opcode, insn.operand) {
        case (.ldc, .constantPool(let index)), (.ldcW, .constantPool(let index)):
            guard case .class(let nameIndex) = try poolEntry(index) else { return false }
            cause = missing.cause(ofLoading: try utf8(at: nameIndex))
            pushes = 1
        case (.new_, .constantPool(let index)):
            cause = missing.cause(ofLoading: try className(at: index))
            pushes = 1
        case (.anewarray, .constantPool(let index)):
            cause = missing.cause(ofLoading: try className(at: index))
            pops = 1
            pushes = 1
        case (.multianewarray, .multiArray(let index, let dimensions)):
            cause = missing.cause(ofLoading: try className(at: index))
            pops = dimensions
            pushes = 1
        case (.checkcast, .constantPool(let index)), (.instanceof, .constantPool(let index)):
            cause = missing.cause(ofLoading: try className(at: index))
            nullPasses = true
        case (.getstatic, .constantPool(let index)), (.putstatic, .constantPool(let index)),
            (.getfield, .constantPool(let index)), (.putfield, .constantPool(let index)):
            guard case .fieldref(let owner, _) = try poolEntry(index) else { return false }
            cause = missing.cause(ofLoading: try className(at: owner))
            let isInstance = insn.opcode == .getfield || insn.opcode == .putfield
            let isPut = insn.opcode == .putstatic || insn.opcode == .putfield
            pops = (isInstance ? 1 : 0) + (isPut ? 1 : 0)
            pushes = isPut ? 0 : 1
        case (.invokevirtual, _), (.invokespecial, _), (.invokestatic, _), (.invokeinterface, _):
            guard let (owner, descriptor) = try invokeTarget(insn) else { return false }
            cause = missing.cause(ofLoading: owner)
            guard cause != nil else { return false }
            let parsed = try parseMethodDescriptor(descriptor)
            pops = parsed.parameters.count + (insn.opcode == .invokestatic ? 0 : 1)
            pushes = parsed.returns == nil ? 0 : 1
        case (.invokedynamic, .invokeDynamic(let index)):
            guard case .invokeDynamic(let bootstrapIndex, let natIndex) = try poolEntry(index),
                bootstrapIndex < classFile.bootstrapMethods.count
            else { return false }
            let (_, descriptor) = try nameAndType(at: natIndex)
            cause = missing.cause(ofDescriptor: descriptor)
            for argument in classFile.bootstrapMethods[bootstrapIndex].argumentIndices where cause == nil {
                cause = try missingBootstrapArgument(argument)
            }
            guard cause != nil else { return false }
            let parsed = try parseMethodDescriptor(descriptor)
            pops = parsed.parameters.count
            pushes = 1
        default:
            return false
        }
        guard let cause else { return false }
        guard depth >= pops, depth > 0 || !nullPasses else {
            throw fail("operand stack underflow", at: insn.offset)
        }

        let (label, length) = stringConstant(cause, prefix: ".missing")
        let throwCall = "  call void @spacebound_throw_missing_class(ptr \(constPtr(label, length)))"
        if nullPasses {
            // Null stays null for the cast and reads as 0 for `instanceof`.
            let value = fresh("%v")
            let isNull = fresh("%z")
            let bad = fresh("%Miss")
            let ok = fresh("%Null")
            emit("  \(value) = load i64, ptr \(slot(depth - 1))")
            emit("  \(isNull) = icmp eq i64 \(value), 0")
            emit("  br i1 \(isNull), label \(ok), label \(bad)")
            emit("\(String(bad.dropFirst())):")
            emit(throwCall)
            emit("  br label \(ok)")
            emit("\(String(ok.dropFirst())):")
        } else {
            emit(throwCall)
            depth -= pops
            // The value is never read: the check below always leaves.
            for _ in 0 ..< pushes {
                emit("  store i64 0, ptr \(slot(depth))")
                depth += 1
            }
        }
        emitPendingCheck(at: insn.offset)
        return true
    }

    private func invokeTarget(_ insn: Instruction) throws -> (owner: String, descriptor: String)? {
        let index: Int
        switch insn.operand {
        case .constantPool(let i): index = i
        case .invokeInterface(let i, _): index = i
        default: return nil
        }
        switch try poolEntry(index) {
        case .methodref(let owner, let nat), .interfaceMethodref(let owner, let nat):
            return (try className(at: owner), try nameAndType(at: nat).1)
        default:
            return nil
        }
    }

    /// Linking a call site resolves every static argument: method types load
    /// the classes in their descriptor, method handles also their owner.
    private func missingBootstrapArgument(_ index: Int) throws -> String? {
        let missing = context.missingClasses
        switch try poolEntry(index) {
        case .class(let nameIndex):
            return missing.cause(ofLoading: try utf8(at: nameIndex))
        case .methodType(let descriptorIndex):
            return missing.cause(ofDescriptor: try utf8(at: descriptorIndex))
        case .methodHandle(_, let refIndex):
            switch try poolEntry(refIndex) {
            case .fieldref(let owner, let nat), .methodref(let owner, let nat),
                .interfaceMethodref(let owner, let nat):
                if let found = missing.cause(ofLoading: try className(at: owner)) { return found }
                return missing.cause(ofDescriptor: try nameAndType(at: nat).1)
            default:
                return nil
            }
        default:
            return nil
        }
    }
}
