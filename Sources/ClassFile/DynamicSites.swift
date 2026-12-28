import Foundation

/// The compiler does the work of the bootstrap methods that `javac` names. A
/// call through another one becomes a call of a static method that is added to
/// the class. When it first runs, it calls the bootstrap method, and it keeps
/// the target of the call site. In Java:
///
///     private static MethodHandle site$0;
///
///     private static R site$0(A a, B b) {
///         MethodHandle target = site$0;
///         return (R) (target != null ? target : link$0()).invokeExact(a, b);
///     }
///
///     private static MethodHandle link$0() {
///         Lookup caller = MethodHandles.lookup();
///         MethodHandle bootstrap = caller.findStatic(...);
///         return site$0 = DynamicSites.link(caller, bootstrap, name, type, new Object[] {...});
///     }
let dynamicSitePrefix = "spacebound$site$"

private let methodHandle = "java/lang/invoke/MethodHandle"
private let lookup = "java/lang/invoke/MethodHandles$Lookup"
private let linker = "java/lang/invoke/DynamicSites"

struct DynamicSites {
    private(set) var pool: PoolBuilder
    private(set) var fields: [FieldInfo] = []
    private(set) var methods: [MethodInfo] = []
    private let thisClass: String
    private let isInterface: Bool
    private let bootstrapMethods: [BootstrapMethod]
    private let original: ConstantPool

    init(thisClass: String, isInterface: Bool, bootstrapMethods: [BootstrapMethod], pool: ConstantPool) {
        self.thisClass = thisClass
        self.isInterface = isInterface
        self.bootstrapMethods = bootstrapMethods
        self.original = pool
        self.pool = PoolBuilder(pool)
    }

    /// The bootstrap methods that code generation knows.
    private static let lowered: Set<String> = [
        "java/lang/invoke/LambdaMetafactory", "java/lang/invoke/StringConcatFactory",
        "java/lang/runtime/ObjectMethods", "java/lang/runtime/SwitchBootstraps",
    ]

    /// `methods` with a static call in place of each dynamic one.
    mutating func link(_ methods: [MethodInfo]) throws -> [MethodInfo] {
        guard bootstrapMethods.contains(where: { isCustom($0) }) else { return methods }
        return try methods.map { method in
            guard let code = method.code else { return method }
            var bytes = code.code
            for instruction in code.instructions where instruction.opcode == .invokedynamic {
                guard case .invokeDynamic(let index) = instruction.operand,
                    let target = try addSite(for: index)
                else { continue }
                bytes.replaceSubrange(
                    instruction.offset..<instruction.offset + 5, with: [0xB8] + target + [0, 0])
            }
            guard bytes != code.code else { return method }
            return MethodInfo(
                accessFlags: method.accessFlags, name: method.name, descriptor: method.descriptor,
                attributes: method.attributes,
                code: CodeAttribute(
                    maxStack: code.maxStack, maxLocals: code.maxLocals, code: bytes,
                    instructions: try disassemble(bytes, source: thisClass), exceptionTable: code.exceptionTable,
                    attributes: code.attributes, lineNumbers: code.lineNumbers))
        }
    }

    private func isCustom(_ bootstrap: BootstrapMethod) -> Bool {
        guard let handle = member(ofHandle: bootstrap.methodHandleIndex) else { return false }
        return !Self.lowered.contains(handle.owner)
    }

    private struct Member {
        let kind: UInt8
        let owner: String
        let name: String
        let descriptor: String
    }

    private func member(ofHandle index: Int) -> Member? {
        guard case .methodHandle(let kind, let reference)? = try? original.entry(at: index, source: thisClass) else {
            return nil
        }
        let place: (owner: Int, nameAndType: Int)
        switch try? original.entry(at: reference, source: thisClass) {
        case .methodref(let owner, let nat): place = (owner, nat)
        case .interfaceMethodref(let owner, let nat): place = (owner, nat)
        case .fieldref(let owner, let nat): place = (owner, nat)
        default: return nil
        }
        guard let owner = try? original.className(at: place.owner, source: thisClass),
            let (name, descriptor) = try? original.nameAndType(at: place.nameAndType, source: thisClass)
        else { return nil }
        return Member(kind: kind, owner: owner, name: name, descriptor: descriptor)
    }

    /// Adds the members for one call site. Nil leaves the call as it is, for
    /// code generation to report.
    private mutating func addSite(for index: Int) throws -> [UInt8]? {
        guard case .invokeDynamic(let number, let nat) = try original.entry(at: index, source: thisClass),
            number < bootstrapMethods.count, isCustom(bootstrapMethods[number]),
            case let (name, descriptor) = try original.nameAndType(at: nat, source: thisClass),
            let close = descriptor.firstIndex(of: ")"), let loads = argumentLoads(descriptor[..<close])
        else { return nil }
        let bootstrap = bootstrapMethods[number]
        let before = pool
        let site = dynamicSitePrefix + String(fields.count)
        let owner = pool.add(class: thisClass)
        let field = operand(pool.add(field: site, "L\(methodHandle);", owner: owner))

        // link$n
        var code = MethodCode()
        code.call(&pool, 0xB8, "java/lang/invoke/MethodHandles", "lookup", "()L\(lookup);")
        code.bytes.append(0x59)
        guard addConstant(bootstrap.methodHandleIndex, to: &code) else {
            pool = before
            return nil
        }
        code.load(&pool, text: name)
        addType(descriptor, to: &code)
        code.push(bootstrap.argumentIndices.count)
        code.bytes += [0xBD] + operand(pool.add(class: "java/lang/Object"))
        for (i, argument) in bootstrap.argumentIndices.enumerated() {
            code.bytes.append(0x59)
            code.push(i)
            guard addConstant(argument, to: &code) else {
                pool = before
                return nil
            }
            code.bytes.append(0x53)
        }
        code.call(
            &pool, 0xB8, linker, "link",
            "(L\(lookup);L\(methodHandle);Ljava/lang/String;Ljava/lang/invoke/MethodType;[Ljava/lang/Object;)L\(methodHandle);")
        code.bytes += [0x59, 0xB3] + field + [0xB0]
        let link = "\(site)$link"
        try add(link, "()L\(methodHandle);", code: code.bytes, maxStack: 16, maxLocals: 0)

        // site$n
        let linkReference = operand(pool.add(method: link, "()L\(methodHandle);", owner: owner, isInterface: isInterface))
        var call: [UInt8] = [0xB2] + field + [0x59, 0xC7, 0, 7, 0x57, 0xB8] + linkReference
        var slot = 0
        for load in loads {
            call += slot < 256 ? [load.opcode, UInt8(slot)] : [0xC4, load.opcode, UInt8(slot >> 8), UInt8(slot & 0xFF)]
            slot += load.slots
        }
        let exact = pool.add(
            method: "invokeExact", descriptor, owner: pool.add(class: methodHandle), isInterface: false)
        call += [0xB6] + operand(exact) + [CallClass.returnOpcode(of: descriptor)]
        try add(site, descriptor, code: call, maxStack: slot + 3, maxLocals: slot)
        fields.append(FieldInfo(
            // static synthetic, private volatile in a class
            accessFlags: isInterface ? 0x1009 : 0x104A, name: site, descriptor: "L\(methodHandle);", attributes: []))
        return operand(pool.add(method: site, descriptor, owner: owner, isInterface: isInterface))
    }

    private mutating func add(_ name: String, _ descriptor: String, code: [UInt8], maxStack: Int, maxLocals: Int) throws {
        methods.append(MethodInfo(
            // private static synthetic
            accessFlags: 0x100A, name: name, descriptor: descriptor, attributes: [],
            code: CodeAttribute(
                maxStack: maxStack, maxLocals: maxLocals, code: code,
                instructions: try disassemble(code, source: thisClass), exceptionTable: [], attributes: [])))
    }

    private func operand(_ index: Int) -> [UInt8] { [UInt8(index >> 8), UInt8(index & 0xFF)] }

    private mutating func addType(_ descriptor: String, to code: inout MethodCode) {
        code.load(&pool, text: descriptor)
        code.load(pool.add(class: thisClass))
        code.call(&pool, 0xB6, "java/lang/Class", "getClassLoader", "()Ljava/lang/ClassLoader;")
        code.call(
            &pool, 0xB8, "java/lang/invoke/MethodType", "fromMethodDescriptorString",
            "(Ljava/lang/String;Ljava/lang/ClassLoader;)Ljava/lang/invoke/MethodType;")
    }

    /// Pushes a constant of the class as an object.
    private mutating func addConstant(_ index: Int, to code: inout MethodCode) -> Bool {
        func box(_ type: String, _ letter: String) {
            code.call(&pool, 0xB8, "java/lang/\(type)", "valueOf", "(\(letter))Ljava/lang/\(type);")
        }
        switch try? original.entry(at: index, source: thisClass) {
        case .string, .class: code.load(index)
        case .integer:
            code.load(index)
            box("Integer", "I")
        case .float:
            code.load(index)
            box("Float", "F")
        case .long:
            code.bytes += [0x14] + operand(index)
            box("Long", "J")
        case .double:
            code.bytes += [0x14] + operand(index)
            box("Double", "D")
        case .methodType(let descriptor):
            guard let text = try? original.utf8(at: descriptor, source: thisClass) else { return false }
            addType(text, to: &code)
        case .methodHandle:
            guard let member = member(ofHandle: index) else { return false }
            addHandle(member, to: &code)
        default: return false
        }
        return true
    }

    /// Finds the member as a program would, so that the analysis keeps it.
    private mutating func addHandle(_ member: Member, to code: inout MethodCode) {
        code.call(&pool, 0xB8, "java/lang/invoke/MethodHandles", "lookup", "()L\(lookup);")
        code.load(pool.add(class: member.owner))
        let type = "Ljava/lang/invoke/MethodType;"
        switch member.kind {
        case 1...4:
            code.load(&pool, text: member.name)
            addClass(of: member.descriptor, to: &code)
            let name = ["findGetter", "findStaticGetter", "findSetter", "findStaticSetter"][Int(member.kind) - 1]
            code.call(
                &pool, 0xB6, lookup, name,
                "(Ljava/lang/Class;Ljava/lang/String;Ljava/lang/Class;)L\(methodHandle);")
        case 8:
            addType(member.descriptor, to: &code)
            code.call(&pool, 0xB6, lookup, "findConstructor", "(Ljava/lang/Class;\(type))L\(methodHandle);")
        case 7:
            code.load(&pool, text: member.name)
            addType(member.descriptor, to: &code)
            code.load(pool.add(class: thisClass))
            code.call(
                &pool, 0xB6, lookup, "findSpecial",
                "(Ljava/lang/Class;Ljava/lang/String;\(type)Ljava/lang/Class;)L\(methodHandle);")
        default:
            code.load(&pool, text: member.name)
            addType(member.descriptor, to: &code)
            code.call(
                &pool, 0xB6, lookup, member.kind == 6 ? "findStatic" : "findVirtual",
                "(Ljava/lang/Class;Ljava/lang/String;\(type))L\(methodHandle);")
        }
    }

    private mutating func addClass(of descriptor: String, to code: inout MethodCode) {
        let boxes = [
            "Z": "Boolean", "B": "Byte", "C": "Character", "S": "Short", "I": "Integer", "J": "Long", "F": "Float",
            "D": "Double",
        ]
        if let box = boxes[descriptor] {
            let field = pool.add(field: "TYPE", "Ljava/lang/Class;", owner: pool.add(class: "java/lang/\(box)"))
            code.bytes += [0xB2] + operand(field)
        } else {
            code.load(pool.add(class: descriptor.hasPrefix("L") ? String(descriptor.dropFirst().dropLast()) : descriptor))
        }
    }
}

/// Code without branches or variables.
private struct MethodCode {
    var bytes: [UInt8] = []

    mutating func load(_ constant: Int) { bytes += [0x13, UInt8(constant >> 8), UInt8(constant & 0xFF)] }

    mutating func load(_ pool: inout PoolBuilder, text: String) { load(pool.add(string: text)) }

    mutating func push(_ number: Int) { bytes += [0x11, UInt8(number >> 8), UInt8(number & 0xFF)] }

    mutating func call(_ pool: inout PoolBuilder, _ opcode: UInt8, _ owner: String, _ name: String, _ descriptor: String) {
        let method = pool.add(method: name, descriptor, owner: pool.add(class: owner), isInterface: false)
        bytes += [opcode, UInt8(method >> 8), UInt8(method & 0xFF)]
    }
}
