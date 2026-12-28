import ClassFile

/// How one value is adapted from the erased SAM (or a captured factory
/// argument) to the implementation method's parameter or return.
public indirect enum LambdaAdapt: Sendable, Equatable {
    /// Same JVM type. Captures still need an i64 slot unpacked.
    case same
    case checkcast(String)
    case intToLong
    case intToFloat
    case intToDouble
    case longToFloat
    case longToDouble
    case floatToDouble
    /// Box a primitive of this descriptor.
    case box(String)
    /// Take the primitive of this descriptor out of its box, then widen it.
    case unbox(String, LambdaAdapt)
    /// Implementation returns a value the SAM discards.
    case drop
}

/// One implementation operand, in parameter order. Instance handles include
/// the receiver as the first operand.
public enum LambdaOperand: Sendable, Equatable {
    case capture(index: Int, adapt: LambdaAdapt, descriptor: String)
    case argument(index: Int, adapt: LambdaAdapt, descriptor: String)
}

/// A `LambdaMetafactory.metafactory` call site lowered to one closure.
public struct LambdaSite: Sendable, Equatable {
    public let samName: String
    public let samDescriptor: String
    public let interfaceName: String
    /// 5 invokeVirtual, 6 invokeStatic, 7 invokeSpecial, 8 newInvokeSpecial,
    /// 9 invokeInterface.
    public let implKind: UInt8
    public let implOwner: String
    public let implName: String
    public let implDescriptor: String
    /// Factory parameters, which are the captured values.
    public let captureDescriptors: [String]
    public let operands: [LambdaOperand]
    /// Nil when both the implementation and the SAM return void.
    /// Constructor sites convert the new instance to the SAM return.
    public let returnAdapt: LambdaAdapt?
    public let samReturnDescriptor: String
    /// The other interfaces of the closure, which a cast to several types
    /// gives it: `(Runnable & Serializable) () -> run()`.
    public let markers: [String]
    /// The same lambda for each other descriptor by which its method can be
    /// called: that of the method it overrides in a generic interface.
    public let bridges: [LambdaSite]
    /// The types that the lambda has in place of those of `samDescriptor`.
    public let instantiatedDescriptor: String
    /// The method in the class file, before `methodReferenceName` replaces it.
    public let namedImplementation: (kind: UInt8, owner: String, name: String, descriptor: String)

    public static func == (a: LambdaSite, b: LambdaSite) -> Bool {
        a.samName == b.samName && a.samDescriptor == b.samDescriptor && a.interfaceName == b.interfaceName
            && a.implKind == b.implKind && a.implOwner == b.implOwner && a.implName == b.implName
            && a.implDescriptor == b.implDescriptor && a.captureDescriptors == b.captureDescriptors
            && a.operands == b.operands && a.returnAdapt == b.returnAdapt
            && a.samReturnDescriptor == b.samReturnDescriptor && a.markers == b.markers && a.bridges == b.bridges
            && a.instantiatedDescriptor == b.instantiatedDescriptor && a.namedImplementation == b.namedImplementation
    }

    public var isConstructor: Bool { implKind == 8 }
    public var implTakesReceiver: Bool { implKind == 5 || implKind == 7 || implKind == 9 }
    public var implIsStatic: Bool { implKind == 6 }
}

public enum LambdaParse: Sendable, Equatable {
    case notLambda
    case site(LambdaSite)
    /// The bootstrap is `metafactory`, but this compiler cannot lower it.
    case invalid(String)
}

/// Classify one `invokedynamic` constant. `notLambda` leaves string
/// concatenation and every other bootstrap to the caller.
public func parseLambdaMetafactory(classFile: ClassFile, invokeDynamicIndex: Int) -> LambdaParse {
    guard let entry = try? classFile.pool.entry(at: invokeDynamicIndex, source: classFile.thisClass),
        case .invokeDynamic(let bootstrapIndex, let natIndex) = entry,
        bootstrapIndex < classFile.bootstrapMethods.count
    else {
        return .notLambda
    }
    let bootstrap = classFile.bootstrapMethods[bootstrapIndex]
    guard let bsm = try? classFile.pool.entry(at: bootstrap.methodHandleIndex, source: classFile.thisClass),
        case .methodHandle(_, let bsmRef) = bsm,
        let target = try? classFile.pool.entry(at: bsmRef, source: classFile.thisClass),
        case .methodref(let ownerIndex, let bsmNat) = target,
        let owner = try? classFile.pool.className(at: ownerIndex, source: classFile.thisClass),
        let (bsmName, _) = try? classFile.pool.nameAndType(at: bsmNat, source: classFile.thisClass)
    else {
        return .notLambda
    }
    guard owner == "java/lang/invoke/LambdaMetafactory",
        bsmName == "metafactory" || bsmName == "altMetafactory"
    else {
        return .notLambda
    }
    guard let (samName, factoryDescriptor) = try? classFile.pool.nameAndType(
        at: natIndex, source: classFile.thisClass)
    else {
        return .invalid("malformed lambda call site")
    }
    do {
        return .site(try linkLambda(
            classFile: classFile, bootstrap: bootstrap, isAlternative: bsmName == "altMetafactory",
            samName: samName, factoryDescriptor: factoryDescriptor))
    } catch let error as LambdaSiteError {
        return .invalid(error.message)
    } catch {
        return .invalid("malformed lambda call site")
    }
}

private struct LambdaSiteError: Error {
    let message: String
}

private func linkLambda(
    classFile: ClassFile, bootstrap: BootstrapMethod, isAlternative: Bool, samName: String,
    factoryDescriptor: String, bridge: String? = nil
) throws -> LambdaSite {
    let source = classFile.thisClass
    let arguments = bootstrap.argumentIndices
    guard arguments.count == 3 || isAlternative && arguments.count > 3 else {
        throw LambdaSiteError(message: "lambda metafactory has \(arguments.count) arguments")
    }
    var markers: [String] = []
    var bridges: [String] = []
    if isAlternative {
        (markers, bridges) = try lambdaOptions(classFile, options: arguments.dropFirst(3))
    }
    let samDescriptor = try bridge
        ?? methodTypeDescriptor(classFile, index: bootstrap.argumentIndices[0], source: source)
    let instantiated = try methodTypeDescriptor(classFile, index: bootstrap.argumentIndices[2], source: source)
    guard let handle = try? classFile.pool.entry(at: bootstrap.argumentIndices[1], source: source),
        case .methodHandle(let handleKind, let refIndex) = handle
    else {
        throw LambdaSiteError(message: "lambda implementation is not a method handle")
    }
    guard handleKind >= 5 && handleKind <= 9 else {
        throw LambdaSiteError(message: "lambda method handle kind \(handleKind) is not supported")
    }
    guard let ref = try? classFile.pool.entry(at: refIndex, source: source) else {
        throw LambdaSiteError(message: "malformed lambda method handle")
    }
    let ownerIndex: Int
    let natIndex: Int
    switch ref {
    case .methodref(let owner, let nat), .interfaceMethodref(let owner, let nat):
        ownerIndex = owner
        natIndex = nat
    default:
        throw LambdaSiteError(message: "lambda method handle does not name a method")
    }
    var kind = handleKind
    var implOwner = try classFile.pool.className(at: ownerIndex, source: source)
    var (implName, implDescriptor) = try classFile.pool.nameAndType(at: natIndex, source: source)
    let named = (kind: kind, owner: implOwner, name: implName, descriptor: implDescriptor)
    let referenceName = methodReferenceName(kind: handleKind, refIndex: refIndex)
    if let reference = classFile.methods.first(where: { $0.name == referenceName }) {
        (kind, implOwner) = (6, classFile.thisClass)
        (implName, implDescriptor) = (reference.name, reference.descriptor)
    }
    let factory = try splitMethod(factoryDescriptor)
    let sam = try splitMethod(samDescriptor)
    let inst = try splitMethod(instantiated)
    let impl = try splitMethod(implDescriptor)
    guard factory.ret.hasPrefix("L"), factory.ret.hasSuffix(";") else {
        throw LambdaSiteError(message: "lambda factory must return an interface")
    }
    let interfaceName = String(factory.ret.dropFirst().dropLast())
    guard sam.params.count == inst.params.count else {
        throw LambdaSiteError(message: "lambda sam arity does not match the instantiated type")
    }
    var implParams = impl.params
    if kind == 5 || kind == 7 || kind == 9 {
        implParams.insert("L\(implOwner);", at: 0)
    }
    let provided = factory.params.count + inst.params.count
    guard implParams.count == provided else {
        throw LambdaSiteError(
            message: "lambda method handle \(implOwner).\(implName)\(implDescriptor) does not match the call site")
    }
    var operands: [LambdaOperand] = []
    for index in 0 ..< implParams.count {
        if index < factory.params.count {
            let from = factory.params[index]
            let adapt = try lambdaAdapt(from: from, to: implParams[index])
            operands.append(.capture(index: index, adapt: adapt, descriptor: from))
        } else {
            let arg = index - factory.params.count
            let adapt = try lambdaAdapt(
                from: sam.params[arg], to: implParams[index], boxedAs: inst.params[arg])
            operands.append(.argument(index: arg, adapt: adapt, descriptor: sam.params[arg]))
        }
    }
    let returnAdapt: LambdaAdapt?
    if kind == 8 {
        returnAdapt = sam.ret == "V" ? .drop : try lambdaAdapt(from: "L\(implOwner);", to: sam.ret)
    } else if sam.ret == "V" && impl.ret == "V" {
        returnAdapt = nil
    } else if sam.ret == "V" {
        returnAdapt = .drop
    } else if impl.ret == "V" {
        throw LambdaSiteError(message: "lambda target returns void")
    } else {
        returnAdapt = try lambdaAdapt(from: impl.ret, to: sam.ret)
    }
    return LambdaSite(
        samName: samName, samDescriptor: samDescriptor, interfaceName: interfaceName,
        implKind: kind, implOwner: implOwner, implName: implName, implDescriptor: implDescriptor,
        captureDescriptors: factory.params, operands: operands, returnAdapt: returnAdapt,
        samReturnDescriptor: sam.ret, markers: markers,
        bridges: bridge != nil ? [] : try bridges.filter { $0 != samDescriptor }.map {
            try linkLambda(
                classFile: classFile, bootstrap: bootstrap, isAlternative: isAlternative, samName: samName,
                factoryDescriptor: factoryDescriptor, bridge: $0)
        },
        instantiatedDescriptor: instantiated, namedImplementation: named)
}

/// The interfaces that the options of `altMetafactory` add: flags, then a
/// count and the interfaces for flag 2, then a count and the bridge methods
/// for flag 4. Flag 1 makes the closure `Serializable`.
private func lambdaOptions(
    _ classFile: ClassFile, options: ArraySlice<Int>
) throws -> (markers: [String], bridges: [String]) {
    var rest = options
    func nextNumber() throws -> Int {
        guard let index = rest.popFirst(),
            case .integer(let value)? = try? classFile.pool.entry(at: index, source: classFile.thisClass)
        else { throw LambdaSiteError(message: "malformed options of a lambda") }
        return Int(value)
    }
    let flags = try nextNumber()
    var markers = flags & 1 != 0 ? ["java/io/Serializable"] : []
    if flags & 2 != 0 {
        for _ in 0..<(try nextNumber()) {
            guard let index = rest.popFirst(),
                let name = try? classFile.pool.className(at: index, source: classFile.thisClass)
            else { throw LambdaSiteError(message: "malformed options of a lambda") }
            if !markers.contains(name) { markers.append(name) }
        }
    }
    // javac sets the flag with a count of 0 on every serializable lambda.
    var bridges: [String] = []
    if flags & 4 != 0 {
        for _ in 0..<(try nextNumber()) {
            guard let index = rest.popFirst() else { throw LambdaSiteError(message: "malformed options of a lambda") }
            bridges.append(try methodTypeDescriptor(classFile, index: index, source: classFile.thisClass))
        }
    }
    return (markers, bridges)
}

private func methodTypeDescriptor(_ classFile: ClassFile, index: Int, source: String) throws -> String {
    guard let entry = try? classFile.pool.entry(at: index, source: source),
        case .methodType(let descriptorIndex) = entry
    else {
        throw LambdaSiteError(message: "lambda metafactory argument is not a method type")
    }
    return try classFile.pool.utf8(at: descriptorIndex, source: source)
}

private func splitMethod(_ descriptor: String) throws -> (params: [String], ret: String) {
    var cursor = descriptor[...]
    guard cursor.first == "(" else {
        throw LambdaSiteError(message: "malformed descriptor `\(descriptor)`")
    }
    cursor = cursor.dropFirst()
    var params: [String] = []
    while cursor.first != ")" {
        guard let field = readField(&cursor) else {
            throw LambdaSiteError(message: "malformed descriptor `\(descriptor)`")
        }
        params.append(field)
    }
    cursor = cursor.dropFirst()
    if cursor == "V" {
        return (params, "V")
    }
    guard let ret = readField(&cursor), cursor.isEmpty else {
        throw LambdaSiteError(message: "malformed descriptor `\(descriptor)`")
    }
    return (params, ret)
}

private func readField(_ cursor: inout Substring) -> String? {
    let original = cursor
    var index = original.startIndex
    while index < original.endIndex && original[index] == "[" {
        index = original.index(after: index)
    }
    guard index < original.endIndex else { return nil }
    let first = original[index]
    index = original.index(after: index)
    if first == "L" {
        guard let semi = original[index...].firstIndex(of: ";") else { return nil }
        index = original.index(after: semi)
    } else {
        switch first {
        case "B", "C", "S", "Z", "I", "F", "J", "D":
            break
        default:
            return nil
        }
    }
    cursor = original[index...]
    return String(original[original.startIndex..<index])
}

private enum LambdaKind {
    case int32, int64, float32, double64, reference
}

private func lambdaKind(_ descriptor: String) -> LambdaKind? {
    switch descriptor {
    case "B", "C", "S", "Z", "I": return .int32
    case "J": return .int64
    case "F": return .float32
    case "D": return .double64
    default:
        if descriptor.hasPrefix("L") || descriptor.hasPrefix("[") { return .reference }
        return nil
    }
}

private let primitiveOfBox = [
    "Ljava/lang/Boolean;": "Z", "Ljava/lang/Byte;": "B", "Ljava/lang/Character;": "C",
    "Ljava/lang/Short;": "S", "Ljava/lang/Integer;": "I", "Ljava/lang/Long;": "J",
    "Ljava/lang/Float;": "F", "Ljava/lang/Double;": "D",
]

/// `boxedAs` is the type the call site gives a value that the interface
/// declares as `Object`.
private func lambdaAdapt(from: String, to: String, boxedAs: String? = nil) throws -> LambdaAdapt {
    if from == to { return .same }
    guard let src = lambdaKind(from), let dst = lambdaKind(to) else {
        throw LambdaSiteError(message: "lambda adaptation from \(from) to \(to) is not supported")
    }
    switch (src, dst) {
    case (.reference, .reference):
        if to == "Ljava/lang/Object;" { return .same }
        return .checkcast(referenceName(to))
    case (.reference, _):
        if let primitive = primitiveOfBox[boxedAs ?? from] {
            return .unbox(primitive, try lambdaAdapt(from: primitive, to: to))
        }
        // LambdaMetafactory casts a reference result to the wrapper of the
        // primitive the instantiated type asks for, then unboxes it.
        return .unbox(to, .same)
    case (_, .reference):
        return .box(from)
    case (.int32, .int32):
        if from == "Z" || to == "Z" { break }
        return .same
    case (.int32, .int64):
        if from == "Z" || to == "Z" { break }
        return .intToLong
    case (.int32, .float32):
        if from == "Z" { break }
        return .intToFloat
    case (.int32, .double64):
        if from == "Z" { break }
        return .intToDouble
    case (.int64, .float32):
        return .longToFloat
    case (.int64, .double64):
        return .longToDouble
    case (.float32, .double64):
        return .floatToDouble
    default:
        break
    }
    throw LambdaSiteError(message: "lambda adaptation from \(from) to \(to) is not supported")
}

private func referenceName(_ descriptor: String) -> String {
    if descriptor.hasPrefix("L"), descriptor.hasSuffix(";") {
        return String(descriptor.dropFirst().dropLast())
    }
    return descriptor
}

/// The place in the source program of an error in a method that this compiler
/// added for a method reference: the reference itself.
public func methodReferenceDiagnostic(
    _ diagnostic: UnsupportedDiagnostic, in classFile: ClassFile
) -> UnsupportedDiagnostic {
    let name = diagnostic.context.methodName
    guard name.hasPrefix(methodReferencePrefix), classFile.thisClass == diagnostic.context.className else {
        return diagnostic
    }
    for method in classFile.methods {
        for insn in method.code?.instructions ?? [] {
            if case .invokeDynamic(let index) = insn.operand,
                case .site(let site) = parseLambdaMetafactory(classFile: classFile, invokeDynamicIndex: index),
                site.implName == name
            {
                return UnsupportedDiagnostic(
                    context: MethodContext(
                        className: classFile.thisClass, methodName: method.name, descriptor: method.descriptor),
                    offset: insn.offset, message: diagnostic.message)
            }
        }
    }
    return diagnostic
}
