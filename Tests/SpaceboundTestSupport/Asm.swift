import Foundation

import ClassFile

/// Minimal class-file assembler for analysis and driver tests: pool dedup,
/// methods with code and exception handlers, configurable hierarchy.
public final class Asm {
    private var pool: [UInt8] = []
    private var nextIndex = 1
    private var utf8Cache: [String: Int] = [:]
    private var classCache: [String: Int] = [:]

    public init() {}

    private func emit(_ bytes: [UInt8]) {
        pool += bytes
    }

    private func u16(_ v: Int) {
        pool.append(UInt8(v >> 8))
        pool.append(UInt8(v & 0xFF))
    }

    public func utf8(_ s: String) -> Int {
        if let hit = utf8Cache[s] { return hit }
        let bytes = Array(s.utf8)
        let index = nextIndex
        nextIndex += 1
        emit([1])
        u16(bytes.count)
        pool += bytes
        utf8Cache[s] = index
        return index
    }

    // NOTE: dependencies must be built BEFORE claiming the entry's own
    // index and emitting its bytes; argument evaluation order would
    // otherwise interleave entries and corrupt the pool.
    public func klass(_ name: String) -> Int {
        if let hit = classCache[name] { return hit }
        let nameIndex = utf8(name)
        let index = nextIndex
        nextIndex += 1
        emit([7])
        u16(nameIndex)
        classCache[name] = index
        return index
    }

    public func nat(name: String, desc: String) -> Int {
        let nameIndex = utf8(name)
        let descIndex = utf8(desc)
        let index = nextIndex
        nextIndex += 1
        emit([12])
        u16(nameIndex)
        u16(descIndex)
        return index
    }

    public func methodref(owner: String, name: String, desc: String) -> Int {
        let ownerIndex = klass(owner)
        let natIndex = nat(name: name, desc: desc)
        let index = nextIndex
        nextIndex += 1
        emit([10])
        u16(ownerIndex)
        u16(natIndex)
        return index
    }

    public func interfaceMethodref(owner: String, name: String, desc: String) -> Int {
        let ownerIndex = klass(owner)
        let natIndex = nat(name: name, desc: desc)
        let index = nextIndex
        nextIndex += 1
        emit([11])
        u16(ownerIndex)
        u16(natIndex)
        return index
    }

    public func fieldref(owner: String, name: String, desc: String) -> Int {
        let ownerIndex = klass(owner)
        let natIndex = nat(name: name, desc: desc)
        let index = nextIndex
        nextIndex += 1
        emit([9])
        u16(ownerIndex)
        u16(natIndex)
        return index
    }

    public func string(_ s: String) -> Int {
        let stringIndex = utf8(s)
        let index = nextIndex
        nextIndex += 1
        emit([8])
        u16(stringIndex)
        return index
    }

    public func indy(bootstrap: Int = 0, name: String, desc: String) -> Int {
        let natIndex = nat(name: name, desc: desc)
        let index = nextIndex
        nextIndex += 1
        emit([18])
        u16(bootstrap)
        u16(natIndex)
        return index
    }

    public struct AsmMethod {
        public var access: UInt16
        public var name: String
        public var desc: String
        public var maxStack: Int
        public var maxLocals: Int
        public var code: [UInt8]
        public var handlers: [(start: Int, end: Int, handler: Int, catch: String?)]

        public init(
            access: UInt16, name: String, desc: String,
            maxStack: Int, maxLocals: Int, code: [UInt8],
            handlers: [(start: Int, end: Int, handler: Int, catch: String?)] = []
        ) {
            self.access = access
            self.name = name
            self.desc = desc
            self.maxStack = maxStack
            self.maxLocals = maxLocals
            self.code = code
            self.handlers = handlers
        }
    }

    /// A field without attributes.
    public struct AsmField {
        public var access: UInt16
        public var name: String
        public var desc: String

        public init(access: UInt16 = 0x0001, name: String, desc: String) {
            self.access = access
            self.name = name
            self.desc = desc
        }
    }

    public func buildData(
        thisClass: String, superClass: String? = "java/lang/Object",
        interfaces: [String] = [], access: UInt16 = 0x0021,
        fields: [AsmField] = [], methods: [AsmMethod]
    ) -> Data {
        var methodBytes: [UInt8] = []
        func mu16(_ v: Int, into b: inout [UInt8]) {
            b.append(UInt8(v >> 8))
            b.append(UInt8(v & 0xFF))
        }
        func mu32(_ v: Int, into b: inout [UInt8]) {
            b.append(UInt8((v >> 24) & 0xFF))
            b.append(UInt8((v >> 16) & 0xFF))
            b.append(UInt8((v >> 8) & 0xFF))
            b.append(UInt8(v & 0xFF))
        }
        _ = klass(thisClass)
        if let superClass { _ = klass(superClass) }
        interfaces.forEach { _ = klass($0) }
        let codeName = utf8("Code")
        for m in methods {
            var mb: [UInt8] = []
            mu16(Int(m.access), into: &mb)
            mu16(utf8(m.name), into: &mb)
            mu16(utf8(m.desc), into: &mb)
            mu16(1, into: &mb)
            mu16(codeName, into: &mb)
            var cb: [UInt8] = []
            mu16(m.maxStack, into: &cb)
            mu16(m.maxLocals, into: &cb)
            mu32(m.code.count, into: &cb)
            cb += m.code
            mu16(m.handlers.count, into: &cb)
            for h in m.handlers {
                mu16(h.start, into: &cb)
                mu16(h.end, into: &cb)
                mu16(h.handler, into: &cb)
                mu16(h.catch.map { klass($0) } ?? 0, into: &cb)
            }
            mu16(0, into: &cb)
            mu32(cb.count, into: &mb)
            mb += cb
            methodBytes += mb
        }
        var fieldBytes: [UInt8] = []
        for field in fields {
            mu16(Int(field.access), into: &fieldBytes)
            mu16(utf8(field.name), into: &fieldBytes)
            mu16(utf8(field.desc), into: &fieldBytes)
            mu16(0, into: &fieldBytes)
        }
        _ = klass(thisClass)
        let superIndex = superClass.map { klass($0) } ?? 0
        let thisIndex = classCache[thisClass]!
        var head: [UInt8] = [0xCA, 0xFE, 0xBA, 0xBE, 0x00, 0x00, 0x00, 0x3D]
        head.append(UInt8(nextIndex >> 8))
        head.append(UInt8(nextIndex & 0xFF))
        var out = head + pool
        out += [UInt8(access >> 8), UInt8(access & 0xFF)]
        out += [UInt8(thisIndex >> 8), UInt8(thisIndex & 0xFF)]
        out += [UInt8(superIndex >> 8), UInt8(superIndex & 0xFF)]
        out += [UInt8(interfaces.count >> 8), UInt8(interfaces.count & 0xFF)]
        for interface in interfaces {
            let i = klass(interface)
            out += [UInt8(i >> 8), UInt8(i & 0xFF)]
        }
        out += [UInt8(fields.count >> 8), UInt8(fields.count & 0xFF)]
        out += fieldBytes
        out += [UInt8(methods.count >> 8), UInt8(methods.count & 0xFF)]
        out += methodBytes
        out += [0x00, 0x00]
        return Data(out)
    }

    public func build(
        thisClass: String, superClass: String? = "java/lang/Object",
        interfaces: [String] = [], access: UInt16 = 0x0021,
        fields: [AsmField] = [], methods: [AsmMethod]
    ) -> ClassFile {
        let parsed = try! ClassFile.parse(
            buildData(
                thisClass: thisClass, superClass: superClass, interfaces: interfaces,
                access: access, fields: fields, methods: methods),
            source: "asm:\(thisClass)")
        assert(parsed.thisClass == thisClass)
        return parsed
    }
}