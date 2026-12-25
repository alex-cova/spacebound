import Foundation

/// One member value from a `RuntimeVisibleAnnotations` attribute. String,
/// primitive, and `Class` values lower to annotation instances; every other
/// shape is parsed (so malformed bytes still fail loudly) but marked for a
/// loud run-time throw when queried.
public enum AnnotationValue: Sendable {
    case string(String)
    case primitive(tag: UInt8, bits: UInt64)
    case className(String)
    case enumConst(type: String, name: String)
    case nested(RuntimeAnnotation)
    case array([AnnotationValue])
}

/// One `name = value` pair of an annotation usage.
public struct AnnotationMember: Sendable {
    public let name: String
    public let value: AnnotationValue

    public init(name: String, value: AnnotationValue) {
        self.name = name
        self.value = value
    }
}

/// One annotation usage: the annotation type as a binary name plus members.
/// `type` comes from the usage descriptor (`Lpkg/Foo;` becomes `pkg/Foo`).
public struct RuntimeAnnotation: Sendable {
    public let type: String
    public let members: [AnnotationMember]

    public init(type: String, members: [AnnotationMember]) {
        self.type = type
        self.members = members
    }
}

/// Parse every `RuntimeVisibleAnnotations` attribute in `attributes`.
/// `RuntimeInvisibleAnnotations` (CLASS retention and below) are skipped by
/// construction, which is what makes non-runtime annotations invisible.
public func runtimeAnnotations(
    of attributes: [AttributeInfo], pool: ConstantPool, source: String
) throws -> [RuntimeAnnotation] {
    var out: [RuntimeAnnotation] = []
    for attribute in attributes where attribute.name == "RuntimeVisibleAnnotations" {
        var reader = AnnotationReader(
            bytes: [UInt8](attribute.data), pool: pool, source: source)
        let count = try reader.u16()
        for _ in 0..<count {
            out.append(try reader.annotation())
        }
        try reader.expectEnd(attribute: attribute.name)
    }
    return out
}

/// The runtime-visible annotations of each parameter in the descriptor.
public func runtimeParameterAnnotations(
    of method: MethodInfo, in classFile: ClassFile, source: String
) throws -> [[RuntimeAnnotation]] {
    let name = "RuntimeVisibleParameterAnnotations"
    guard let attribute = method.attributes.first(where: { $0.name == name }) else { return [] }
    var reader = AnnotationReader(
        bytes: [UInt8](attribute.data), pool: classFile.pool, source: source)
    var out: [[RuntimeAnnotation]] = []
    for _ in 0..<(try reader.u8()) {
        var annotations: [RuntimeAnnotation] = []
        for _ in 0..<(try reader.u16()) { annotations.append(try reader.annotation()) }
        out.append(annotations)
    }
    try reader.expectEnd(attribute: name)
    // javac leaves the outer instance of an inner class constructor out of
    // the attribute, though the descriptor has it.
    if method.name == "<init>", isInnerMemberClass(classFile, source: source),
        out.count + 1 == parameterCount(of: method.descriptor)
    {
        out.insert([], at: 0)
    }
    return out
}

/// One entry of a `MethodParameters` attribute. `name` is nil for a
/// parameter without one.
public struct MethodParameter: Sendable {
    public let name: String?
    public let accessFlags: Int
}

public func methodParameters(
    of method: MethodInfo, pool: ConstantPool, source: String
) throws -> [MethodParameter] {
    guard let attribute = method.attributes.first(where: { $0.name == "MethodParameters" }) else { return [] }
    var reader = AnnotationReader(bytes: [UInt8](attribute.data), pool: pool, source: source)
    var out: [MethodParameter] = []
    for _ in 0..<(try reader.u8()) {
        let index = try reader.u16()
        out.append(MethodParameter(
            name: index == 0 ? nil : try reader.utf8(at: index), accessFlags: try reader.u16()))
    }
    try reader.expectEnd(attribute: attribute.name)
    return out
}

/// Whether the class is a non-static member of another class.
private func isInnerMemberClass(_ classFile: ClassFile, source: String) -> Bool {
    guard let attribute = classFile.attributes.first(where: { $0.name == "InnerClasses" }) else { return false }
    let bytes = [UInt8](attribute.data)
    func u16(_ at: Int) -> Int { Int(bytes[at]) << 8 | Int(bytes[at + 1]) }
    // count, then { inner_class, outer_class, inner_name, access_flags }
    for at in stride(from: 2, to: bytes.count - 7, by: 8)
    where (try? classFile.pool.className(at: u16(at), source: source)) == classFile.thisClass {
        return u16(at + 2) != 0 && u16(at + 6) & 0x0008 == 0
    }
    return false
}

private func parameterCount(of descriptor: String) -> Int {
    var count = 0
    var characters = descriptor.dropFirst().makeIterator()
    while var character = characters.next(), character != ")" {
        while character == "[", let next = characters.next() { character = next }
        if character == "L" { while let next = characters.next(), next != ";" {} }
        count += 1
    }
    return count
}

private struct AnnotationReader {
    let bytes: [UInt8]
    let pool: ConstantPool
    let source: String
    var offset = 0

    mutating func u8() throws -> UInt8 {
        guard offset < bytes.count else {
            throw ClassFileError(
                source: source, offset: nil,
                message: "truncated RuntimeVisibleAnnotations attribute")
        }
        defer { offset += 1 }
        return bytes[offset]
    }

    mutating func u16() throws -> Int {
        let hi = Int(try u8())
        let lo = Int(try u8())
        return (hi << 8) | lo
    }

    mutating func utf8(at index: Int) throws -> String {
        try pool.utf8(at: index, source: source)
    }

    mutating func annotation() throws -> RuntimeAnnotation {
        let typeDescriptor = try utf8(at: u16())
        let pairCount = try u16()
        var members: [AnnotationMember] = []
        for _ in 0..<pairCount {
            let name = try utf8(at: u16())
            members.append(AnnotationMember(name: name, value: try elementValue()))
        }
        return RuntimeAnnotation(type: annotationBinaryName(typeDescriptor), members: members)
    }

    mutating func elementValue() throws -> AnnotationValue {
        let tag = try u8()
        switch tag {
        case UInt8(ascii: "B"), UInt8(ascii: "C"), UInt8(ascii: "I"),
            UInt8(ascii: "S"), UInt8(ascii: "Z"):
            let index = try u16()
            guard case .integer(let v) = try pool.entry(at: index, source: source) else {
                throw ClassFileError(
                    source: source, offset: nil,
                    message: "annotation member is not an Integer constant")
            }
            return .primitive(tag: tag, bits: UInt64(bitPattern: Int64(v)))
        case UInt8(ascii: "J"):
            let index = try u16()
            guard case .long(let v) = try pool.entry(at: index, source: source) else {
                throw ClassFileError(
                    source: source, offset: nil,
                    message: "annotation member is not a Long constant")
            }
            return .primitive(tag: tag, bits: UInt64(bitPattern: v))
        case UInt8(ascii: "F"):
            let index = try u16()
            guard case .float(let v) = try pool.entry(at: index, source: source) else {
                throw ClassFileError(
                    source: source, offset: nil,
                    message: "annotation member is not a Float constant")
            }
            return .primitive(tag: tag, bits: UInt64(v.bitPattern))
        case UInt8(ascii: "D"):
            let index = try u16()
            guard case .double(let v) = try pool.entry(at: index, source: source) else {
                throw ClassFileError(
                    source: source, offset: nil,
                    message: "annotation member is not a Double constant")
            }
            return .primitive(tag: tag, bits: v.bitPattern)
        case UInt8(ascii: "s"):
            // JVMS 4.7.16.1: `s` points at a CONSTANT_Utf8 directly.
            return .string(try utf8(at: u16()))
        case UInt8(ascii: "e"):
            let typeName = try utf8(at: u16())
            let constName = try utf8(at: u16())
            return .enumConst(type: annotationBinaryName(typeName), name: constName)
        case UInt8(ascii: "c"):
            return .className(try utf8(at: u16()))
        case UInt8(ascii: "@"):
            return .nested(try annotation())
        case UInt8(ascii: "["):
            let count = try u16()
            var values: [AnnotationValue] = []
            for _ in 0..<count {
                values.append(try elementValue())
            }
            return .array(values)
        default:
            throw ClassFileError(
                source: source, offset: nil,
                message: "unknown annotation element tag \(tag)")
        }
    }

    func expectEnd(attribute: String) throws {
        if offset != bytes.count {
            throw ClassFileError(
                source: source, offset: nil,
                message: "trailing bytes in \(attribute) attribute")
        }
    }
}

/// `Lpkg/Foo;` becomes `pkg/Foo`. Anything else passes through for the
/// query path to reject (it cannot name a real annotation type).
func annotationBinaryName(_ descriptor: String) -> String {
    if descriptor.hasPrefix("L"), descriptor.hasSuffix(";") {
        return String(descriptor.dropFirst().dropLast())
    }
    return descriptor
}
