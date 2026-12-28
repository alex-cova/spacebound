import Foundation

/// Calls to many JDK methods compile to runtime functions, which have no
/// address a lambda object could hold. A reference such as `String::length`
/// therefore points to a static method that this compiler adds to the class
/// and that makes the call in bytecode, as if it were written
/// `s -> s.length()`. The final methods of `Object` are like that in every
/// type, and the compiler names the interface in `Part::getClass`.
public let methodReferencePrefix = "spacebound$ref$"

/// The name of the added method for one method handle.
public func methodReferenceName(kind: UInt8, refIndex: Int) -> String {
    "\(methodReferencePrefix)\(kind)$\(refIndex)"
}

private let finalObjectMethods: Set<String> = [
    "getClass()Ljava/lang/Class;", "notify()V", "notifyAll()V", "wait()V", "wait(J)V", "wait(JI)V",
]

func methodReferenceTargets(
    thisClass: String, bootstrapMethods: [BootstrapMethod], pool: ConstantPool, source: String
) throws -> [MethodInfo] {
    var seen: Set<String> = []
    var out: [MethodInfo] = []
    for bootstrap in bootstrapMethods where bootstrap.argumentIndices.count >= 3 {
        // The arguments of `LambdaMetafactory`: type, implementation, type.
        guard case .methodType? = try? pool.entry(at: bootstrap.argumentIndices[0], source: source),
            case .methodHandle(let kind, let refIndex)? =
                try? pool.entry(at: bootstrap.argumentIndices[1], source: source)
        else { continue }
        let ownerIndex: Int
        let natIndex: Int
        let isInterface: Bool
        switch try pool.entry(at: refIndex, source: source) {
        case .methodref(let owner, let nat): (ownerIndex, natIndex, isInterface) = (owner, nat, false)
        case .interfaceMethodref(let owner, let nat): (ownerIndex, natIndex, isInterface) = (owner, nat, true)
        default: continue
        }
        let owner = try pool.className(at: ownerIndex, source: source)
        let name = methodReferenceName(kind: kind, refIndex: refIndex)
        let (called, descriptor) = try pool.nameAndType(at: natIndex, source: source)
        guard owner.hasPrefix("java/") && owner != thisClass || finalObjectMethods.contains(called + descriptor),
            seen.insert(name).inserted
        else { continue }
        if let method = try methodReferenceTarget(
            name: name, kind: kind, owner: owner, ownerIndex: ownerIndex, refIndex: refIndex,
            descriptor: descriptor, isInterface: isInterface, source: source)
        {
            out.append(method)
        }
    }
    return out
}

private func methodReferenceTarget(
    name: String, kind: UInt8, owner: String, ownerIndex: Int, refIndex: Int, descriptor: String,
    isInterface: Bool, source: String
) throws -> MethodInfo? {
    guard let close = descriptor.firstIndex(of: ")"), let arguments = argumentLoads(descriptor[..<close])
    else { return nil }
    let receiver = "L\(owner);"
    var parameters = String(descriptor[..<close].dropFirst())
    var returns = String(descriptor[descriptor.index(after: close)...])
    var loads = arguments
    var code: [UInt8] = []
    let index = [UInt8(refIndex >> 8), UInt8(refIndex & 0xFF)]
    var invoke: [UInt8]
    switch kind {
    case 5, 9:
        parameters = receiver + parameters
        loads.insert((0x19, 1), at: 0)
        if kind == 5 {
            invoke = [0xB6] + index
        } else {
            invoke = [0xB9] + index + [UInt8(loads.reduce(0) { $0 + $1.slots }), 0]
        }
    case 6:
        invoke = [0xB8] + index
    case 8:
        returns = receiver
        code = [0xBB, UInt8(ownerIndex >> 8), UInt8(ownerIndex & 0xFF), 0x59]
        invoke = [0xB7] + index
    default:
        return nil
    }
    var slot = 0
    for load in loads {
        code += [load.opcode, UInt8(slot)]
        slot += load.slots
    }
    code += invoke
    switch returns.first {
    case "V": code.append(0xB1)
    case "J": code.append(0xAD)
    case "F": code.append(0xAE)
    case "D": code.append(0xAF)
    case "L", "[": code.append(0xB0)
    default: code.append(0xAC)
    }
    return MethodInfo(
        // private static synthetic
        accessFlags: 0x100A, name: name, descriptor: "(\(parameters))\(returns)", attributes: [],
        code: CodeAttribute(
            maxStack: slot + 2, maxLocals: slot, code: code,
            instructions: try disassemble(code, source: source), exceptionTable: [], attributes: []))
}

/// The load instruction and slot count of each parameter in `(...`.
func argumentLoads(_ parameters: Substring) -> [(opcode: UInt8, slots: Int)]? {
    var out: [(opcode: UInt8, slots: Int)] = []
    var rest = parameters.dropFirst()
    while let first = rest.first {
        switch first {
        case "J": out.append((0x16, 2))
        case "F": out.append((0x17, 1))
        case "D": out.append((0x18, 2))
        case "L", "[":
            out.append((0x19, 1))
            rest = rest.drop { $0 == "[" }
            if rest.first == "L" {
                guard let end = rest.firstIndex(of: ";") else { return nil }
                rest = rest[end...]
            }
        default: out.append((0x15, 1))
        }
        rest = rest.dropFirst()
    }
    return out
}

extension ClassFile {
    /// The methods that reflection can find.
    public var reflectedMethods: [MethodInfo] {
        methods.filter {
            $0.name != "<clinit>" && !$0.name.hasPrefix(methodReferencePrefix) && !$0.name.hasPrefix(dynamicSitePrefix)
        }
    }

    /// The fields that reflection can find.
    public var reflectedFields: [FieldInfo] { fields.filter { !$0.name.hasPrefix(dynamicSitePrefix) } }
}
