import Hashing
import Foundation

/// A method a Java subclass overrides by calling a handler interface.
public struct SubclassAdapterMethod: Sendable {
    public var name: String
    public var descriptor: String
    public var accessFlags: UInt16

    public init(name: String, descriptor: String, accessFlags: UInt16) {
        self.name = name
        self.descriptor = descriptor
        self.accessFlags = accessFlags
    }
}

/// A public base-class constructor the adapter mirrors.
public struct SubclassAdapterConstructor: Sendable {
    public var descriptor: String
    public var factoryName: String

    public init(descriptor: String, factoryName: String) {
        self.descriptor = descriptor
        self.factoryName = factoryName
    }
}

/// The synthetic classes and factory names for one Swift-implemented class.
public struct SubclassAdapterResult: Sendable {
    public var adapter: ClassFile
    public var handler: ClassFile
    public var adapterName: String
    public var handlerName: String
    public var factories: [(name: String, descriptor: String)]
}

/// Builds a concrete Java subclass that delegates every declared overridable
/// method to an interface implemented by a Swift callback proxy.
public enum SubclassAdapter {
    public static func make(
        baseName: String, handlerName: String, adapterName: String,
        methods: [SubclassAdapterMethod], constructors: [SubclassAdapterConstructor]
    ) throws -> SubclassAdapterResult {
        guard !methods.isEmpty, !constructors.isEmpty else {
            throw ClassFileError(source: baseName, offset: nil, message: "no overridable methods or constructors")
        }
        let handlerPool = PoolBuilder()
        var handlerMethods: [MethodInfo] = []
        for method in methods {
            handlerMethods.append(MethodInfo(
                accessFlags: 0x0401, name: method.name, descriptor: method.descriptor,
                attributes: [], code: nil))
        }
        let handlerFile = ClassFile(
            minorVersion: 0, majorVersion: 61, accessFlags: 0x0601,
            thisClass: handlerName, superClass: "java/lang/Object", interfaces: [],
            fields: [], methods: handlerMethods, attributes: [],
            pool: handlerPool.build(), bootstrapMethods: [], sourceDigest: nil)

        var pool = PoolBuilder()
        let handlerClass = pool.add(class: handlerName)
        let adapterClass = pool.add(class: adapterName)
        let baseClass = pool.add(class: baseName)
        let fieldRef = pool.add(field: "handler", "L\(handlerName);", owner: adapterClass)
        let fields = [FieldInfo(accessFlags: 0x0012, name: "handler", descriptor: "L\(handlerName);", attributes: [])]
        var adapterMethods: [MethodInfo] = []
        var factories: [(name: String, descriptor: String)] = []

        func operand(_ index: Int) throws -> [UInt8] {
            guard index <= 0xFFFF else {
                throw ClassFileError(source: adapterName, offset: nil, message: "constant pool too large")
            }
            return [UInt8(index >> 8), UInt8(index & 0xFF)]
        }
        func loadOp(_ opcode: UInt8, _ slot: Int) -> [UInt8] {
            opcode == 0x2A || opcode == 0x2B || opcode == 0x2C || opcode == 0x2D
                ? [opcode] : [opcode, UInt8(truncatingIfNeeded: slot)]
        }
        func parameterLoads(_ descriptor: String) throws -> (loads: [(opcode: UInt8, slots: Int)], slots: Int, params: String) {
            guard let close = descriptor.firstIndex(of: ")") else {
                throw ClassFileError(source: adapterName, offset: nil, message: "bad descriptor \(descriptor)")
            }
            let params = String(descriptor[descriptor.index(after: descriptor.startIndex) ..< close])
            guard let loads = argumentLoads(descriptor[descriptor.startIndex ..< close]) else {
                throw ClassFileError(source: adapterName, offset: nil, message: "bad descriptor \(descriptor)")
            }
            return (loads, loads.reduce(0) { $0 + $1.slots }, params)
        }
        func makeCode(_ bytes: [UInt8], maxStack: Int, maxLocals: Int, source: String) throws -> CodeAttribute {
            CodeAttribute(
                maxStack: maxStack, maxLocals: maxLocals, code: bytes,
                instructions: try disassemble(bytes, source: source), exceptionTable: [], attributes: [])
        }

        // Constructors and static factories.
        for (index, constructor) in constructors.enumerated() {
            let base = try parameterLoads(constructor.descriptor)
            let constructorDescriptor = "(\(base.params)L\(handlerName);)V"
            var code: [UInt8] = [0x2A] // aload_0
            var slot = 1
            for load in base.loads {
                code += loadOp(load.opcode, slot)
                slot += load.slots
            }
            let superInit = try operand(pool.add(
                method: "<init>", constructor.descriptor, owner: baseClass, isInterface: false))
            code += [0xB7] + superInit // invokespecial
            code += [0x2A, 0x19, UInt8(truncatingIfNeeded: slot), 0xB5] + (try operand(fieldRef))
            code.append(0xB1) // return
            adapterMethods.append(MethodInfo(
                accessFlags: 0x0001, name: "<init>", descriptor: constructorDescriptor, attributes: [],
                code: try makeCode(code, maxStack: 2 + base.slots, maxLocals: slot + 1, source: adapterName)))

            let factoryDescriptor = "(L\(handlerName);\(base.params))L\(baseName);"
            var factory: [UInt8] = [0xBB] + (try operand(adapterClass)) + [0x59] // new + dup
            var factorySlot = 1
            for load in base.loads {
                factory += loadOp(load.opcode, factorySlot)
                factorySlot += load.slots
            }
            factory.append(0x2A) // handler at local 0
            let adapterInit = try operand(pool.add(
                method: "<init>", constructorDescriptor, owner: adapterClass, isInterface: false))
            factory += [0xB7] + adapterInit + [0xB0] // invokespecial, areturn
            adapterMethods.append(MethodInfo(
                accessFlags: 0x0009, name: constructor.factoryName, descriptor: factoryDescriptor, attributes: [],
                code: try makeCode(factory, maxStack: 2 + base.slots + 1, maxLocals: factorySlot, source: adapterName)))
            factories.append((constructor.factoryName, factoryDescriptor))
        }

        // Overrides that forward to the handler interface.
        for method in methods {
            let args = try parameterLoads(method.descriptor)
            var code: [UInt8] = [0x2A, 0xB4] + (try operand(fieldRef)) // aload_0, getfield handler
            var slot = 1
            for load in args.loads {
                code += loadOp(load.opcode, slot)
                slot += load.slots
            }
            let handlerRef = try operand(pool.add(
                method: method.name, method.descriptor, owner: handlerClass, isInterface: true))
            let argumentSlots = 1 + args.slots
            code += [0xB9] + handlerRef + [UInt8(truncatingIfNeeded: argumentSlots), 0]
            code.append(CallClass.returnOpcode(of: method.descriptor))
            let flags: UInt16 = (method.accessFlags & 0x0004) != 0 ? 0x0004 : 0x0001
            adapterMethods.append(MethodInfo(
                accessFlags: flags, name: method.name, descriptor: method.descriptor, attributes: [],
                code: try makeCode(code, maxStack: 1 + args.slots, maxLocals: 1 + args.slots, source: adapterName)))
        }

        var digest = SHA256.Digest()
        let signature = [baseName, handlerName, adapterName] + methods.map { $0.name + $0.descriptor }
        for item in signature { digest.update(item) }
        let adapterFile = ClassFile(
            minorVersion: 0, majorVersion: 61, accessFlags: 0x0021,
            thisClass: adapterName, superClass: baseName, interfaces: [],
            fields: fields, methods: adapterMethods, attributes: [],
            pool: pool.build(), bootstrapMethods: [], sourceDigest: digest.finalize())
        return SubclassAdapterResult(
            adapter: adapterFile, handler: handlerFile, adapterName: adapterName,
            handlerName: handlerName, factories: factories)
    }
}
