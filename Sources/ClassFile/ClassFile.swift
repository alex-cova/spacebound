import Foundation
import Hashing
@_exported import Library

/// Raw attribute: name resolved, bytes kept for later stages.
public struct AttributeInfo: Sendable {
    public let name: String
    public let data: Data
}

public struct FieldInfo: Sendable {
    public let accessFlags: UInt16
    public let name: String
    public let descriptor: String
    public let attributes: [AttributeInfo]
}

public struct ExceptionHandler: Sendable {
    public let startPC: Int
    public let endPC: Int
    public let handlerPC: Int
    /// Binary name of the catch type, nil for finally (`catch_type == 0`).
    public let catchType: String?

    public init(startPC: Int, endPC: Int, handlerPC: Int, catchType: String?) {
        self.startPC = startPC
        self.endPC = endPC
        self.handlerPC = handlerPC
        self.catchType = catchType
    }
}

public struct CodeAttribute: Sendable {
    public let maxStack: Int
    public let maxLocals: Int
    public let code: [UInt8]
    public let instructions: [Instruction]
    public let exceptionTable: [ExceptionHandler]
    public let attributes: [AttributeInfo]
    /// Sorted `(start_pc, line)` pairs from `LineNumberTable`, if present.
    public let lineNumbers: [(offset: Int, line: Int)]

    public init(
        maxStack: Int, maxLocals: Int, code: [UInt8], instructions: [Instruction],
        exceptionTable: [ExceptionHandler], attributes: [AttributeInfo],
        lineNumbers: [(offset: Int, line: Int)] = []
    ) {
        self.maxStack = maxStack
        self.maxLocals = maxLocals
        self.code = code
        self.instructions = instructions
        self.exceptionTable = exceptionTable
        self.attributes = attributes
        self.lineNumbers = lineNumbers
    }

    /// Source line for a bytecode offset: the last entry at or before it.
    public func lineNumber(at offset: Int) -> Int? {
        var result: Int?
        for entry in lineNumbers {
            if entry.offset > offset { break }
            result = entry.line
        }
        return result
    }
}

/// One `BootstrapMethods` entry: the bootstrap method plus raw
/// constant-pool indices of its static arguments.
public struct BootstrapMethod: Sendable {
    public let methodHandleIndex: Int
    public let argumentIndices: [Int]

    public init(methodHandleIndex: Int, argumentIndices: [Int]) {
        self.methodHandleIndex = methodHandleIndex
        self.argumentIndices = argumentIndices
    }
}

public struct MethodInfo: Sendable {
    public let accessFlags: UInt16
    public let name: String
    public let descriptor: String
    public let attributes: [AttributeInfo]
    /// Eagerly parsed (including bytecode disassembly) when the method
    /// carries a `Code` attribute.
    public let code: CodeAttribute?

    public init(
        accessFlags: UInt16, name: String, descriptor: String,
        attributes: [AttributeInfo], code: CodeAttribute?
    ) {
        self.accessFlags = accessFlags
        self.name = name
        self.descriptor = descriptor
        self.attributes = attributes
        self.code = code
    }
}

public struct ClassFile: Sendable {
    public let minorVersion: UInt16
    public let majorVersion: UInt16
    public let accessFlags: UInt16
    /// Binary name, e.g. `com/foo/Bar`.
    public let thisClass: String
    /// Nil for `java/lang/Object`.
    public let superClass: String?
    public let interfaces: [String]
    public let fields: [FieldInfo]
    public let methods: [MethodInfo]
    public let attributes: [AttributeInfo]
    public let pool: ConstantPool
    /// Parsed `BootstrapMethods` attribute (empty when absent).
    public let bootstrapMethods: [BootstrapMethod]
    /// Digest of the exact class bytes, or for a `CallClass` of what is in it.
    /// Other synthetic or modified ClassFiles have no source identity.
    public internal(set) var sourceDigest: String? = nil

    /// Parse one class file. Every structural error throws `ClassFileError`
    /// with source and offset.
    public static func parse(_ data: Data, source: String) throws -> ClassFile {
        var reader = ByteReader(data, source: source)
        guard try reader.readU32() == 0xCAFE_BABE else {
            throw ClassFileError(source: source, offset: 0, message: "bad magic (not a class file)")
        }
        let minor = try reader.readU16()
        let major = try reader.readU16()
        var pool = try ConstantPool.parse(reader: &reader)
        let accessFlags = try reader.readU16()
        let thisClass = try pool.className(at: Int(try reader.readU16()), source: source)
        let superIndex = Int(try reader.readU16())
        let superClass = superIndex == 0 ? nil : try pool.className(at: superIndex, source: source)
        let interfaceCount = Int(try reader.readU16())
        var interfaces: [String] = []
        interfaces.reserveCapacity(interfaceCount)
        for _ in 0 ..< interfaceCount {
            interfaces.append(try pool.className(at: Int(try reader.readU16()), source: source))
        }
        let fields = try parseFields(reader: &reader, pool: pool, source: source)
        var methods = try parseMethods(reader: &reader, pool: pool, source: source)
        let attributes = try parseAttributes(reader: &reader, pool: pool, source: source)
        if reader.remaining != 0 {
            throw ClassFileError(
                source: source, offset: reader.offset,
                message: "trailing \(reader.remaining) bytes after class file")
        }
        if major < 49, let changed = try withClassLiterals(methods, thisClass: thisClass, pool: pool) {
            (methods, pool) = changed
        }
        let bootstrapMethods = parseBootstrapMethods(attributes)
        let references = try methodReferenceTargets(
            thisClass: thisClass, bootstrapMethods: bootstrapMethods, pool: pool, source: source)
        var digest = SHA256.Digest()
        data.withUnsafeBytes { digest.update($0) }
        var sites = DynamicSites(
            thisClass: thisClass, isInterface: accessFlags & 0x0200 != 0, bootstrapMethods: bootstrapMethods, pool: pool)
        let linked = try sites.link(methods)
        return ClassFile(
            minorVersion: minor, majorVersion: major, accessFlags: accessFlags,
            thisClass: thisClass, superClass: superClass, interfaces: interfaces,
            fields: fields + sites.fields, methods: linked + references + sites.methods, attributes: attributes,
            pool: sites.fields.isEmpty ? pool : sites.pool.build(),
            bootstrapMethods: bootstrapMethods, sourceDigest: digest.finalize())
    }

    /// The same class with other code for the methods that `replacement` gives
    /// one for. It has to depend on nothing but the class, because the digest
    /// stays.
    public func withCode(_ replacement: (MethodInfo) -> CodeAttribute?) -> ClassFile {
        var changed = false
        let methods = methods.map { method -> MethodInfo in
            guard let code = replacement(method) else { return method }
            changed = true
            return MethodInfo(
                accessFlags: method.accessFlags, name: method.name, descriptor: method.descriptor,
                attributes: method.attributes, code: code)
        }
        guard changed else { return self }
        var file = withMethods(methods)
        file.sourceDigest = sourceDigest
        return file
    }

    /// Same class, with a replacement method list. Fields, the superclass,
    /// and the constant pool stay so instance layout and the compiled
    /// bodies still resolve. Used to publish only methods an archive
    /// actually contains.
    public func withMethods(_ methods: [MethodInfo]) -> ClassFile {
        ClassFile(
            minorVersion: minorVersion, majorVersion: majorVersion, accessFlags: accessFlags,
            thisClass: thisClass, superClass: superClass, interfaces: interfaces,
            fields: fields, methods: methods, attributes: attributes, pool: pool,
            bootstrapMethods: bootstrapMethods)
    }
}

extension ClassFile {
    /// The components of a record, in the order of its header.
    public func recordComponents() throws -> [RecordComponentInfo] {
        guard let record = attributes.first(where: { $0.name == "Record" }) else { return [] }
        var reader = ByteReader(record.data, source: thisClass)
        return try (0..<Int(reader.readU16())).map { _ in
            let name = try pool.utf8(at: Int(try reader.readU16()), source: thisClass)
            let descriptor = try pool.utf8(at: Int(try reader.readU16()), source: thisClass)
            return RecordComponentInfo(
                name: name, descriptor: descriptor,
                attributes: try parseAttributes(reader: &reader, pool: pool, source: thisClass))
        }
    }
}

private func parseAttributes(
    reader: inout ByteReader, pool: ConstantPool, source: String
) throws -> [AttributeInfo] {
    let count = Int(try reader.readU16())
    var out: [AttributeInfo] = []
    out.reserveCapacity(count)
    for _ in 0 ..< count {
        let name = try pool.utf8(at: Int(try reader.readU16()), source: source)
        let length = Int(try reader.readU32())
        let bytes = try reader.readBytes(length)
        try validateAttribute(name: name, bytes: bytes, source: source)
        out.append(AttributeInfo(name: name, data: Data(bytes)))
    }
    return out
}

/// Reject malformed fixed-layout attributes where they enter the model, with
/// the class file's location, rather than trapping later during analysis.
private func validateAttribute(name: String, bytes: [UInt8], source: String) throws {
    func invalid(_ detail: String) -> ClassFileError {
        ClassFileError(source: source, offset: 0, message: "malformed \(name) attribute: \(detail)")
    }
    switch name {
    case "EnclosingMethod":
        guard bytes.count == 4 else { throw invalid("expected 4 bytes, found \(bytes.count)") }
    case "InnerClasses":
        guard bytes.count >= 2, (bytes.count - 2) % 8 == 0 else {
            throw invalid("expected 2 + 8n bytes, found \(bytes.count)")
        }
    case "LineNumberTable":
        guard bytes.count >= 2 else { throw invalid("expected at least 2 bytes, found \(bytes.count)") }
        let count = Int(bytes[0]) << 8 | Int(bytes[1])
        guard bytes.count == 2 + 4 * count else {
            throw invalid("count \(count) needs \(2 + 4 * count) bytes, found \(bytes.count)")
        }
    case "LocalVariableTable", "LocalVariableTypeTable":
        guard bytes.count >= 2 else { throw invalid("expected at least 2 bytes, found \(bytes.count)") }
        let count = Int(bytes[0]) << 8 | Int(bytes[1])
        guard bytes.count == 2 + 10 * count else {
            throw invalid("count \(count) needs \(2 + 10 * count) bytes, found \(bytes.count)")
        }
    case "SourceFile", "Signature", "NestHost", "ConstantValue":
        guard bytes.count == 2 else { throw invalid("expected 2 bytes, found \(bytes.count)") }
    case "NestMembers", "PermittedSubclasses", "Exceptions":
        guard bytes.count >= 2 else { throw invalid("expected at least 2 bytes, found \(bytes.count)") }
        let count = Int(bytes[0]) << 8 | Int(bytes[1])
        guard bytes.count == 2 + 2 * count else {
            throw invalid("count \(count) needs \(2 + 2 * count) bytes, found \(bytes.count)")
        }
    default:
        break
    }
}

private func parseFields(
    reader: inout ByteReader, pool: ConstantPool, source: String
) throws -> [FieldInfo] {
    let count = Int(try reader.readU16())
    var out: [FieldInfo] = []
    out.reserveCapacity(count)
    for _ in 0 ..< count {
        let flags = try reader.readU16()
        let name = try pool.utf8(at: Int(try reader.readU16()), source: source)
        let descriptor = try pool.utf8(at: Int(try reader.readU16()), source: source)
        let attributes = try parseAttributes(reader: &reader, pool: pool, source: source)
        out.append(FieldInfo(
            accessFlags: flags, name: name, descriptor: descriptor, attributes: attributes))
    }
    return out
}

private func parseMethods(
    reader: inout ByteReader, pool: ConstantPool, source: String
) throws -> [MethodInfo] {
    let count = Int(try reader.readU16())
    var out: [MethodInfo] = []
    out.reserveCapacity(count)
    for _ in 0 ..< count {
        let flags = try reader.readU16()
        let name = try pool.utf8(at: Int(try reader.readU16()), source: source)
        let descriptor = try pool.utf8(at: Int(try reader.readU16()), source: source)
        let attributes = try parseAttributes(reader: &reader, pool: pool, source: source)
        var code: CodeAttribute?
        for attribute in attributes where attribute.name == "Code" {
            do {
                code = try parseCode(attribute.data, pool: pool, source: source)
            } catch let error as ClassFileError {
                // Name the method: milestone 3 reports unsupported bytecode
                // with class, method, descriptor, and offset.
                throw ClassFileError(
                    source: error.source, offset: error.offset,
                    message: "in \(name)\(descriptor): \(error.message)")
            }
        }
        out.append(MethodInfo(
            accessFlags: flags, name: name, descriptor: descriptor,
            attributes: attributes, code: code))
    }
    return out
}

private func parseCode(_ data: Data, pool: ConstantPool, source: String) throws -> CodeAttribute {
    var reader = ByteReader(data, source: source)
    let maxStack = Int(try reader.readU16())
    let maxLocals = Int(try reader.readU16())
    let codeLength = Int(try reader.readU32())
    let code = try reader.readBytes(codeLength)
    let tableLength = Int(try reader.readU16())
    var handlers: [ExceptionHandler] = []
    handlers.reserveCapacity(tableLength)
    for _ in 0 ..< tableLength {
        let start = Int(try reader.readU16())
        let end = Int(try reader.readU16())
        let handler = Int(try reader.readU16())
        let catchIndex = Int(try reader.readU16())
        let catchType = catchIndex == 0 ? nil : try pool.className(at: catchIndex, source: source)
        handlers.append(ExceptionHandler(
            startPC: start, endPC: end, handlerPC: handler, catchType: catchType))
    }
    let nested = try parseAttributes(reader: &reader, pool: pool, source: source)
    if reader.remaining != 0 {
        throw ClassFileError(
            source: source, offset: reader.offset,
            message: "trailing \(reader.remaining) bytes in Code attribute")
    }
    let instructions = try disassemble(code, source: source)
    return CodeAttribute(
        maxStack: maxStack, maxLocals: maxLocals, code: code,
        instructions: instructions, exceptionTable: handlers,
        attributes: nested, lineNumbers: parseLineNumbers(nested))
}

/// `BootstrapMethods`: u16 count of (method_ref, u16 num_args, args...).
private func parseBootstrapMethods(_ attributes: [AttributeInfo]) -> [BootstrapMethod] {
    for attribute in attributes where attribute.name == "BootstrapMethods" {
        let bytes = [UInt8](attribute.data)
        guard bytes.count >= 2 else { return [] }
        let count = (Int(bytes[0]) << 8) | Int(bytes[1])
        var out: [BootstrapMethod] = []
        var pos = 2
        for _ in 0 ..< count {
            guard pos + 4 <= bytes.count else { break }
            let methodRef = (Int(bytes[pos]) << 8) | Int(bytes[pos + 1])
            let numArgs = (Int(bytes[pos + 2]) << 8) | Int(bytes[pos + 3])
            pos += 4
            guard pos + numArgs * 2 <= bytes.count else { break }
            var args: [Int] = []
            for _ in 0 ..< numArgs {
                args.append((Int(bytes[pos]) << 8) | Int(bytes[pos + 1]))
                pos += 2
            }
            out.append(BootstrapMethod(methodHandleIndex: methodRef, argumentIndices: args))
        }
        return out
    }
    return []
}

/// A row of `LocalVariableTable`: the name of a local variable in a range of
/// the code.
public struct LocalVariableName: Sendable {
    public let start: Int
    public let end: Int
    public let nameIndex: Int
    public let slot: Int
}

extension CodeAttribute {
    /// The names of local variables, if the class was compiled with them.
    public var localVariableNames: [LocalVariableName] {
        attributes.filter { $0.name == "LocalVariableTable" }.flatMap { attribute -> [LocalVariableName] in
            let bytes = [UInt8](attribute.data)
            func number(_ at: Int) -> Int { Int(bytes[at]) << 8 | Int(bytes[at + 1]) }
            guard bytes.count >= 2 else { return [] }
            return (0..<number(0)).prefix { 2 + 10 * ($0 + 1) <= bytes.count }.map { row in
                let at = 2 + 10 * row
                return LocalVariableName(
                    start: number(at), end: number(at) + number(at + 2), nameIndex: number(at + 4), slot: number(at + 8))
            }
        }
    }
}

/// `LineNumberTable`: u16 count of (start_pc, line_number) pairs.
private func parseLineNumbers(_ attributes: [AttributeInfo]) -> [(offset: Int, line: Int)] {
    for attribute in attributes where attribute.name == "LineNumberTable" {
        let bytes = [UInt8](attribute.data)
        guard bytes.count >= 2 else { return [] }
        let count = (Int(bytes[0]) << 8) | Int(bytes[1])
        var out: [(Int, Int)] = []
        var pos = 2
        for _ in 0 ..< count {
            guard pos + 4 <= bytes.count else { break }
            let start = (Int(bytes[pos]) << 8) | Int(bytes[pos + 1])
            let line = (Int(bytes[pos + 2]) << 8) | Int(bytes[pos + 3])
            out.append((start, line))
            pos += 4
        }
        return out
    }
    return []
}
