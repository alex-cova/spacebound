import Hashing
import Foundation

/// The runtime implements many methods of the JDK itself, and calls to them
/// compile to its functions. For reflection to call such a method, Spacebound
/// adds a class with a static method for each, which makes the call in
/// bytecode. The receiver is its first parameter. The runtime reads the names
/// below, to describe the methods as those of the class of the JDK.
public enum CallClass {
    /// Before the name of the class whose methods it calls.
    public static let prefix = "spacebound/calls/"
    static let staticSuffix = "$static"
    static let constructorName = "new$"
    static let fieldPrefix = "get$"

    public static func contains(_ name: String) -> Bool { name.hasPrefix(prefix) }

    /// The name and descriptor of the method that calls `method` of `owner`.
    public static func method(calling method: MethodInfo, of owner: String) -> (name: String, descriptor: String) {
        if method.name == "<init>" {
            return (constructorName, "\(method.descriptor.dropLast())L\(owner);")
        }
        if method.accessFlags & 0x0008 != 0 { return (method.name + staticSuffix, method.descriptor) }
        return (method.name, "(L\(owner);\(method.descriptor.dropFirst())")
    }

    /// A class that calls `methods` of `target` and reads its static `fields`.
    ///
    /// With `declaration`, a call goes to the method of a superclass or an
    /// interface instead, which can have another descriptor.
    public static func make(
        calling methods: [MethodInfo], reading fields: [FieldInfo], of target: ClassFile, exactly: Bool = false,
        declaration: (MethodInfo) -> (owner: ClassFile, descriptor: String)? = { _ in nil }
    ) throws -> ClassFile {
        var pool = PoolBuilder()
        let name = prefix + target.thisClass
        let owner = pool.add(class: target.thisClass)
        var result: [MethodInfo] = []

        func add(_ name: String, _ descriptor: String, loads: [(opcode: UInt8, slots: Int)], flags: UInt16, code start: [UInt8], call: [UInt8]) throws {
            var code = start
            var slot = 0
            for load in loads {
                code += [load.opcode, UInt8(slot)]
                slot += load.slots
            }
            code += call
            code.append(returnOpcode(of: descriptor))
            result.append(MethodInfo(
                // public static synthetic
                accessFlags: 0x1009 | flags, name: name, descriptor: descriptor, attributes: [],
                code: CodeAttribute(
                    maxStack: slot + 4, maxLocals: slot, code: code,
                    instructions: try disassemble(code, source: name), exceptionTable: [], attributes: [])))
        }

        for method in methods {
            guard let close = method.descriptor.firstIndex(of: ")"),
                var loads = argumentLoads(method.descriptor[..<close]), loads.count < 60
            else { continue }
            let called = declaration(method) ?? (target, method.descriptor)
            let isInterface = called.owner.accessFlags & 0x0200 != 0
            let index = pool.add(
                method: method.name, called.descriptor, owner: pool.add(class: called.owner.thisClass),
                isInterface: isInterface)
            let operand = [UInt8(index >> 8), UInt8(index & 0xFF)]
            let isStatic = method.accessFlags & 0x0008 != 0
            var start: [UInt8] = []
            var call: [UInt8]
            if method.name == "<init>" {
                start = [0xBB, UInt8(owner >> 8), UInt8(owner & 0xFF), 0x59]
                call = [0xB7] + operand
            } else if isStatic {
                call = [0xB8] + operand
            } else {
                loads.insert((0x19, 1), at: 0)
                call = isInterface
                    ? [0xB9] + operand + [UInt8(loads.reduce(0) { $0 + $1.slots }), 0] : [exactly ? 0xB7 : 0xB6] + operand
            }
            let caller = CallClass.method(calling: method, of: target.thisClass)
            // The runtime copies whether the last parameter takes any number of
            // arguments, and whether the method is private.
            try add(
                caller.name, caller.descriptor, loads: loads, flags: method.accessFlags & 0x0082, code: start, call: call)
        }
        for field in fields {
            let read: [UInt8]
            if let constant = try pool.constant(of: field, in: target) {
                let isWide = field.descriptor == "J" || field.descriptor == "D"
                read = [isWide ? 0x14 : 0x13, UInt8(constant >> 8), UInt8(constant & 0xFF)]
            } else {
                let index = pool.add(field: field.name, field.descriptor, owner: owner)
                read = [0xB2, UInt8(index >> 8), UInt8(index & 0xFF)]
            }
            try add(fieldPrefix + field.name, "()" + field.descriptor, loads: [], flags: 0, code: [], call: read)
        }
        var digest = SHA256.Digest()
        func hash(_ text: String) { Array("\(text.utf8.count):\(text)".utf8).withUnsafeBytes { digest.update($0) } }
        for part in [name, String(target.accessFlags), pool.text] { hash(part) }
        for method in result {
            for part in [method.name, method.descriptor, String(method.accessFlags)] { hash(part) }
            hash(String(describing: method.code?.code ?? []))
        }
        return ClassFile(
            // The runtime uses the flags for the class of the JDK, if it has none.
            minorVersion: 0, majorVersion: 61, accessFlags: target.accessFlags & ~0x0600, thisClass: name,
            superClass: "java/lang/Object", interfaces: [], fields: [], methods: result, attributes: [],
            pool: pool.build(), bootstrapMethods: [], sourceDigest: digest.finalize())
    }

    static func returnOpcode(of descriptor: String) -> UInt8 {
        switch descriptor[descriptor.index(after: descriptor.lastIndex(of: ")")!)...].first {
        case "V": 0xB1
        case "J": 0xAD
        case "F": 0xAE
        case "D": 0xAF
        case "L", "[": 0xB0
        default: 0xAC
        }
    }
}

/// The constant pool of a class that Spacebound makes.
struct PoolBuilder {
    private var entries: [ConstantPoolEntry?] = [nil]
    private var bytes: [Int: [UInt8]] = [:]
    private var texts: [String: Int] = [:]

    init() {}

    /// A pool to add entries to.
    init(_ pool: ConstantPool) { (entries, bytes) = pool.contents }

    private mutating func add(_ entry: ConstantPoolEntry) -> Int {
        entries.append(entry)
        return entries.count - 1
    }

    private mutating func add(text: String) -> Int {
        if let index = texts[text] { return index }
        let index = add(.utf8(text))
        bytes[index] = Array(text.utf8)
        texts[text] = index
        return index
    }

    mutating func add(class name: String) -> Int {
        let name = add(text: name)
        return add(.class(nameIndex: name))
    }

    private mutating func add(nameAndType name: String, _ descriptor: String) -> Int {
        let name = add(text: name)
        let descriptor = add(text: descriptor)
        return add(.nameAndType(nameIndex: name, descriptorIndex: descriptor))
    }

    mutating func add(method name: String, _ descriptor: String, owner: Int, isInterface: Bool) -> Int {
        let member = add(nameAndType: name, descriptor)
        return add(
            isInterface
                ? .interfaceMethodref(classIndex: owner, nameAndTypeIndex: member)
                : .methodref(classIndex: owner, nameAndTypeIndex: member))
    }

    mutating func add(field name: String, _ descriptor: String, owner: Int) -> Int {
        let member = add(nameAndType: name, descriptor)
        return add(.fieldref(classIndex: owner, nameAndTypeIndex: member))
    }

    /// The value of a constant, which the compiler copies into its users.
    mutating func constant(of field: FieldInfo, in classFile: ClassFile) throws -> Int? {
        guard let attribute = field.attributes.first(where: { $0.name == "ConstantValue" }), attribute.data.count == 2
        else { return nil }
        let data = [UInt8](attribute.data)
        let index = Int(data[0]) << 8 | Int(data[1])
        switch try classFile.pool.entry(at: index, source: classFile.thisClass) {
        case .string(let text):
            let text = add(text: try classFile.pool.utf8(at: text, source: classFile.thisClass))
            return add(.string(stringIndex: text))
        case let entry:
            let index = add(entry)
            if field.descriptor == "J" || field.descriptor == "D" { entries.append(nil) }
            return index
        }
    }

    /// All entries, to tell two pools apart.
    var text: String { String(describing: entries) }

    func build() -> ConstantPool { ConstantPool(entries: entries, utf8Bytes: bytes) }
}
