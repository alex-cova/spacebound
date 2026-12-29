import Hashing
import Foundation

/// A static method in bytecode that does one thing with a member of a class:
/// it calls a method, makes an object, or reads or writes a field. Its first
/// parameter is the object, unless the member is static or a constructor.
///
/// `spacebound swift` exports these for what Swift does with objects, so that
/// the compiler finds what they reach, initializes classes and picks the
/// method of the object's class as it does for any call.
public struct BridgeMethod: Sendable {
    public enum Action: Sendable {
        case call(isInterface: Bool)
        case callStatic(isInterface: Bool)
        case make
        case read(isStatic: Bool)
        case write
        /// Returns the constant that the static field of this class has.
        case constant(FieldInfo, ClassFile)
    }

    /// The name of the static method.
    public var name: String
    public var action: Action
    /// The class whose member it is, and the member as that class has it.
    public var owner: String
    public var member: String
    public var memberDescriptor: String

    public init(name: String, action: Action, owner: String, member: String, memberDescriptor: String) {
        self.name = name
        self.action = action
        self.owner = owner
        self.member = member
        self.memberDescriptor = memberDescriptor
    }

    /// The descriptor of the static method.
    public var descriptor: String {
        switch action {
        case .call: "(L\(owner);\(memberDescriptor.dropFirst())"
        case .callStatic: memberDescriptor
        case .make: "\(memberDescriptor.dropLast())L\(owner);"
        case .read(let isStatic): "(\(isStatic ? "" : "L\(owner);"))\(memberDescriptor)"
        case .write: "(L\(owner);\(memberDescriptor))V"
        case .constant: "()\(memberDescriptor)"
        }
    }
}

public enum BridgeClass {
    public static let prefix = "spacebound/swift/"

    /// The class `name` with these methods. Their names and descriptors are
    /// different ones.
    public static func make(name: String, methods: [BridgeMethod]) throws -> ClassFile {
        var pool = PoolBuilder()
        var owners: [String: Int] = [:]
        var digest = SHA256.Digest()
        func hash(_ text: String) { Array("\(text.utf8.count):\(text)".utf8).withUnsafeBytes { digest.update($0) } }
        hash(name)
        var result: [MethodInfo] = []
        for method in methods {
            let owner = owners[method.owner] ?? pool.add(class: method.owner)
            owners[method.owner] = owner
            let descriptor = method.descriptor
            guard let close = descriptor.firstIndex(of: ")"), let loads = argumentLoads(descriptor[..<close]) else {
                throw ClassFileError(source: name, offset: nil, message: "bad descriptor \(descriptor)")
            }
            let slots = loads.reduce(0) { $0 + $1.slots }
            func operand(_ index: Int) throws -> [UInt8] {
                guard index <= 0xFFFF else { throw ClassFileError(source: name, offset: nil, message: "too many members") }
                return [UInt8(index >> 8), UInt8(index & 0xFF)]
            }
            var code: [UInt8] = []
            let member: [UInt8]
            switch method.action {
            case .call(let isInterface):
                let index = try operand(pool.add(
                    method: method.member, method.memberDescriptor, owner: owner, isInterface: isInterface))
                member = isInterface ? [0xB9] + index + [UInt8(slots), 0] : [0xB6] + index
            case .callStatic(let isInterface):
                member = [0xB8] + (try operand(pool.add(
                    method: method.member, method.memberDescriptor, owner: owner, isInterface: isInterface)))
            case .make:
                code = [0xBB] + (try operand(owner)) + [0x59]
                member = [0xB7] + (try operand(pool.add(
                    method: method.member, method.memberDescriptor, owner: owner, isInterface: false)))
            case .read(let isStatic):
                member = [isStatic ? 0xB2 : 0xB4]
                    + (try operand(pool.add(field: method.member, method.memberDescriptor, owner: owner)))
            case .constant(let field, let classFile):
                guard let index = try pool.constant(of: field, in: classFile) else {
                    throw ClassFileError(source: name, offset: nil, message: "\(field.name) is not a constant")
                }
                let isWide = field.descriptor == "J" || field.descriptor == "D"
                member = [isWide ? 0x14 : 0x13] + (try operand(index))
            case .write:
                member = [0xB5] + (try operand(pool.add(field: method.member, method.memberDescriptor, owner: owner)))
            }
            // A method takes at most 255 slots.
            var slot = 0
            for load in loads {
                code += [load.opcode, UInt8(slot)]
                slot += load.slots
            }
            code += member
            code.append(CallClass.returnOpcode(of: descriptor))
            for part in [method.name, descriptor] { hash(part) }
            hash(String(describing: code))
            result.append(MethodInfo(
                // public static synthetic
                accessFlags: 0x1009, name: method.name, descriptor: descriptor, attributes: [],
                code: CodeAttribute(
                    maxStack: slots + 4, maxLocals: slots, code: code,
                    instructions: try disassemble(code, source: name), exceptionTable: [], attributes: [])))
        }
        hash(pool.text)
        return ClassFile(
            minorVersion: 0, majorVersion: 61, accessFlags: 0x1031, thisClass: name, superClass: "java/lang/Object",
            interfaces: [], fields: [], methods: result, attributes: [], pool: pool.build(), bootstrapMethods: [],
            sourceDigest: digest.finalize())
    }
}
