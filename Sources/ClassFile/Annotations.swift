import Foundation

/// One member value from a `RuntimeVisibleAnnotations` or an
/// `AnnotationDefault` attribute. A `className` is a descriptor, the type of
/// an `enumConst` a binary name.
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

/// What a member of an annotation type is when a usage leaves it out.
public func annotationDefault(
    of method: MethodInfo, pool: ConstantPool, source: String
) throws -> AnnotationValue? {
    guard let attribute = method.attributes.first(where: { $0.name == "AnnotationDefault" }) else { return nil }
    var reader = AnnotationReader(bytes: [UInt8](attribute.data), pool: pool, source: source)
    let value = try reader.elementValue()
    try reader.expectEnd(attribute: attribute.name)
    return value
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
    if method.name == "<init>", outerInstanceClass(of: classFile.thisClass, in: classFile, source: source) != nil,
        out.count + 1 == parameterTypes(of: method.descriptor).count
    {
        out.insert([], at: 0)
    }
    return out
}

/// A runtime-visible annotation on the type of a field, a method result or a
/// parameter. `parameter` is nil for the first two.
public struct TypeAnnotation: Sendable {
    public let parameter: Int?
    public let annotation: RuntimeAnnotation
}

/// The annotations on the whole type of a field, a method result and the
/// parameters. Annotations on parts of a type, such as the elements of an
/// array or a type argument, and those inside method bodies are left out.
public func runtimeTypeAnnotations(
    of attributes: [AttributeInfo], name member: String, type descriptor: String, in classFile: ClassFile,
    source: String
) throws -> [TypeAnnotation] {
    let name = "RuntimeVisibleTypeAnnotations"
    guard let attribute = attributes.first(where: { $0.name == name }) else { return [] }
    var reader = AnnotationReader(
        bytes: [UInt8](attribute.data), pool: classFile.pool, source: source)
    let parameters = descriptor.hasPrefix("(") ? parameterTypes(of: descriptor) : []
    let result = descriptor.hasPrefix("(")
        ? String(descriptor[descriptor.index(after: descriptor.lastIndex(of: ")")!)...]) : descriptor
    // The outer instance of an inner class constructor is not counted.
    let skipped = member == "<init>"
        && outerInstanceClass(of: classFile.thisClass, in: classFile, source: source) != nil ? 1 : 0
    var out: [TypeAnnotation] = []
    for _ in 0..<(try reader.u16()) {
        let target = try reader.typeAnnotationTarget()
        let annotation = try reader.annotation()
        let type: String
        switch target.kind {
        case 0x13, 0x14: type = result
        case 0x16 where target.index + skipped < parameters.count:
            type = parameters[target.index + skipped]
        default: continue
        }
        // An annotation on an inner class names each class around it.
        guard target.path.allSatisfy({ $0 == 1 }),
            target.path.count == innerClassDepth(of: type, in: classFile, source: source)
        else { continue }
        out.append(TypeAnnotation(
            parameter: target.kind == 0x16 ? target.index + skipped : nil, annotation: annotation))
    }
    try reader.expectEnd(attribute: name)
    return out
}

/// How many classes the type needs an instance of around it.
private func innerClassDepth(of descriptor: String, in classFile: ClassFile, source: String) -> Int {
    guard descriptor.hasPrefix("L") else { return 0 }
    let name = String(descriptor.dropFirst().dropLast())
    guard let outer = outerInstanceClass(of: name, in: classFile, source: source) else { return 0 }
    return 1 + innerClassDepth(of: "L\(outer);", in: classFile, source: source)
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

/// The class that a non-static member class is a member of; nil for any other
/// class.
private func outerInstanceClass(of name: String, in classFile: ClassFile, source: String) -> String? {
    guard let attribute = classFile.attributes.first(where: { $0.name == "InnerClasses" }) else { return nil }
    let bytes = [UInt8](attribute.data)
    func u16(_ at: Int) -> Int { Int(bytes[at]) << 8 | Int(bytes[at + 1]) }
    // count, then { inner_class, outer_class, inner_name, access_flags }
    for at in stride(from: 2, to: bytes.count - 7, by: 8)
    where (try? classFile.pool.className(at: u16(at), source: source)) == name {
        guard u16(at + 2) != 0, u16(at + 6) & 0x0008 == 0 else { return nil }
        return try? classFile.pool.className(at: u16(at + 2), source: source)
    }
    return nil
}

private func parameterTypes(of descriptor: String) -> [String] {
    var types: [String] = []
    var characters = descriptor.dropFirst().makeIterator()
    while var character = characters.next(), character != ")" {
        var type = String(character)
        while character == "[", let next = characters.next() {
            character = next
            type.append(next)
        }
        if character == "L" {
            while let next = characters.next() {
                type.append(next)
                if next == ";" { break }
            }
        }
        types.append(type)
    }
    return types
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

    /// The part of a type annotation before the annotation itself, as it is
    /// on a field, a method or a class. `index` counts parameters, and `path`
    /// has the kind of each step into the type.
    mutating func typeAnnotationTarget() throws -> (kind: UInt8, index: Int, path: [UInt8]) {
        let kind = try u8()
        var index = 0
        switch kind {
        case 0x00, 0x01, 0x16: index = Int(try u8())
        case 0x10, 0x11, 0x12, 0x17: index = try u16()
        case 0x13, 0x14, 0x15: break
        default:
            throw ClassFileError(
                source: source, offset: nil, message: "type annotation target \(kind) outside a method body")
        }
        var path: [UInt8] = []
        for _ in 0..<(try u8()) {
            path.append(try u8())
            _ = try u8()
        }
        return (kind, index, path)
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
