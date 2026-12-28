import Foundation

/// One constant-pool entry. Indices stored raw; resolved via `ConstantPool`.
public enum ConstantPoolEntry: Sendable {
    case utf8(String)
    case integer(Int32)
    case float(Float)
    case long(Int64)
    case double(Double)
    case `class`(nameIndex: Int)
    case string(stringIndex: Int)
    case fieldref(classIndex: Int, nameAndTypeIndex: Int)
    case methodref(classIndex: Int, nameAndTypeIndex: Int)
    case interfaceMethodref(classIndex: Int, nameAndTypeIndex: Int)
    case nameAndType(nameIndex: Int, descriptorIndex: Int)
    case methodHandle(kind: UInt8, referenceIndex: Int)
    case methodType(descriptorIndex: Int)
    case dynamic(bootstrapIndex: Int, nameAndTypeIndex: Int)
    case invokeDynamic(bootstrapIndex: Int, nameAndTypeIndex: Int)
    case module(nameIndex: Int)
    case package(nameIndex: Int)
}

/// 1-based constant pool. `long`/`double` occupy two slots; the second slot
/// reads back as nil.
public struct ConstantPool: Sendable {
    /// Index 0 is always nil; valid entries live at 1 ..< count.
    private let entries: [ConstantPoolEntry?]
    /// Runtime bytes only for Utf8 entries whose bytes are not the UTF-8 of
    /// their `String` view: text with surrogates. ASCII needs no copy.
    private let utf8Bytes: [Int: [UInt8]]

    public var count: Int { entries.count }

    var contents: (entries: [ConstantPoolEntry?], utf8Bytes: [Int: [UInt8]]) { (entries, utf8Bytes) }

    init(entries: [ConstantPoolEntry?], utf8Bytes: [Int: [UInt8]] = [:]) {
        self.entries = entries
        self.utf8Bytes = utf8Bytes
    }

    public func entry(at index: Int, source: String) throws -> ConstantPoolEntry {
        guard index >= 1 && index < entries.count, let entry = entries[index] else {
            throw ClassFileError(
                source: source, offset: nil,
                message: "constant pool index \(index) out of range (size \(entries.count - 1))")
        }
        return entry
    }

    public func utf8(at index: Int, source: String) throws -> String {
        let entry = try entry(at: index, source: source)
        guard case .utf8(let value) = entry else {
            throw ClassFileError(
                source: source, offset: nil,
                message: "constant pool #\(index) is \(entry.tagName), expected Utf8")
        }
        return value
    }

    /// Generalized UTF-8 bytes for a Utf8 constant, preserving unpaired surrogates.
    public func utf8Bytes(at index: Int, source: String) throws -> [UInt8] {
        if let bytes = utf8Bytes[index] { return bytes }
        return Array(try utf8(at: index, source: source).utf8)
    }

    /// Binary name, e.g. `com/foo/Bar`.
    public func className(at index: Int, source: String) throws -> String {
        let entry = try entry(at: index, source: source)
        guard case .class(let nameIndex) = entry else {
            throw ClassFileError(
                source: source, offset: nil,
                message: "constant pool #\(index) is \(entry.tagName), expected Class")
        }
        return try utf8(at: nameIndex, source: source)
    }

    public func nameAndType(at index: Int, source: String) throws -> (name: String, descriptor: String) {
        let entry = try entry(at: index, source: source)
        guard case .nameAndType(let nameIndex, let descriptorIndex) = entry else {
            throw ClassFileError(
                source: source, offset: nil,
                message: "constant pool #\(index) is \(entry.tagName), expected NameAndType")
        }
        return (
            name: try utf8(at: nameIndex, source: source),
            descriptor: try utf8(at: descriptorIndex, source: source))
    }

    /// Iterate every present entry (for `dump`).
    public func allEntries(source: String) -> [(index: Int, entry: ConstantPoolEntry)] {
        var out: [(Int, ConstantPoolEntry)] = []
        for i in 1 ..< entries.count {
            if let entry = entries[i] {
                out.append((i, entry))
            }
        }
        return out
    }

    static func parse(reader: inout ByteReader) throws -> ConstantPool {
        let poolCount = Int(try reader.readU16())
        guard poolCount >= 1 else {
            throw ClassFileError(
                source: reader.source, offset: reader.offset,
                message: "constant pool count is 0")
        }
        var entries: [ConstantPoolEntry?] = Array(repeating: nil, count: poolCount)
        var utf8Bytes: [Int: [UInt8]] = [:]
        var i = 1
        while i < poolCount {
            let tag = try reader.readU8()
            let entry: ConstantPoolEntry
            switch tag {
            case 1:
                let length = Int(try reader.readU16())
                let bytes = try reader.readBytes(length)
                // Identifiers and descriptors are almost always plain ASCII,
                // which Modified UTF-8 and runtime UTF-8 share byte for byte.
                if bytes.allSatisfy({ $0 > 0 && $0 < 0x80 }) {
                    entry = .utf8(String(decoding: bytes, as: UTF8.self))
                } else {
                    let decoded = try decodeModifiedUTF8Bytes(bytes, source: reader.source, offset: reader.offset)
                    let text = stringFromRuntimeUTF8(decoded)
                    if !text.utf8.elementsEqual(decoded) { utf8Bytes[i] = decoded }
                    entry = .utf8(text)
                }
            case 3:
                entry = .integer(Int32(bitPattern: try reader.readU32()))
            case 4:
                entry = .float(Float(bitPattern: try reader.readU32()))
            case 5:
                let high = UInt64(try reader.readU32()) << 32
                entry = .long(Int64(bitPattern: high | UInt64(try reader.readU32())))
            case 6:
                let high = UInt64(try reader.readU32()) << 32
                entry = .double(Double(bitPattern: high | UInt64(try reader.readU32())))
            case 7:
                entry = .class(nameIndex: Int(try reader.readU16()))
            case 8:
                entry = .string(stringIndex: Int(try reader.readU16()))
            case 9:
                entry = .fieldref(
                    classIndex: Int(try reader.readU16()),
                    nameAndTypeIndex: Int(try reader.readU16()))
            case 10:
                entry = .methodref(
                    classIndex: Int(try reader.readU16()),
                    nameAndTypeIndex: Int(try reader.readU16()))
            case 11:
                entry = .interfaceMethodref(
                    classIndex: Int(try reader.readU16()),
                    nameAndTypeIndex: Int(try reader.readU16()))
            case 12:
                entry = .nameAndType(
                    nameIndex: Int(try reader.readU16()),
                    descriptorIndex: Int(try reader.readU16()))
            case 15:
                entry = .methodHandle(
                    kind: try reader.readU8(), referenceIndex: Int(try reader.readU16()))
            case 16:
                entry = .methodType(descriptorIndex: Int(try reader.readU16()))
            case 17:
                entry = .dynamic(
                    bootstrapIndex: Int(try reader.readU16()),
                    nameAndTypeIndex: Int(try reader.readU16()))
            case 18:
                entry = .invokeDynamic(
                    bootstrapIndex: Int(try reader.readU16()),
                    nameAndTypeIndex: Int(try reader.readU16()))
            case 19:
                entry = .module(nameIndex: Int(try reader.readU16()))
            case 20:
                entry = .package(nameIndex: Int(try reader.readU16()))
            default:
                throw ClassFileError(
                    source: reader.source, offset: reader.offset - 1,
                    message: "unknown constant pool tag \(tag) at entry \(i)")
            }
            entries[i] = entry
            // `long` and `double` take up two slots.
            if tag == 5 || tag == 6 {
                i += 2
            } else {
                i += 1
            }
        }
        return ConstantPool(entries: entries, utf8Bytes: utf8Bytes)
    }
}

extension ConstantPoolEntry {
    public var tagName: String {
        switch self {
        case .utf8: return "Utf8"
        case .integer: return "Integer"
        case .float: return "Float"
        case .long: return "Long"
        case .double: return "Double"
        case .class: return "Class"
        case .string: return "String"
        case .fieldref: return "Fieldref"
        case .methodref: return "Methodref"
        case .interfaceMethodref: return "InterfaceMethodref"
        case .nameAndType: return "NameAndType"
        case .methodHandle: return "MethodHandle"
        case .methodType: return "MethodType"
        case .dynamic: return "Dynamic"
        case .invokeDynamic: return "InvokeDynamic"
        case .module: return "Module"
        case .package: return "Package"
        }
    }
}

/// Decode Modified UTF-8 (JVMS §4.4.7) into the runtime's generalized UTF-8.
/// `0xC0 0x80` is U+0000. A surrogate pair becomes one 4-byte sequence.
/// An unpaired surrogate stays a 3-byte sequence so Java UTF-16 units survive.
func decodeModifiedUTF8Bytes(_ bytes: [UInt8], source: String, offset: Int) throws -> [UInt8] {
    var units: [UInt16] = []
    units.reserveCapacity(bytes.count)
    var i = 0
    func fail(_ what: String) -> ClassFileError {
        ClassFileError(source: source, offset: offset, message: "bad Modified UTF-8: \(what)")
    }
    while i < bytes.count {
        let b = bytes[i]
        if b & 0x80 == 0 {
            guard b != 0 else { throw fail("unencoded NUL byte") }
            units.append(UInt16(b))
            i += 1
        } else if b & 0xE0 == 0xC0 {
            guard i + 1 < bytes.count else { throw fail("truncated 2-byte sequence") }
            let c = bytes[i + 1]
            guard c & 0xC0 == 0x80 else { throw fail("bad continuation byte") }
            let v = (UInt32(b & 0x1F) << 6) | UInt32(c & 0x3F)
            units.append(UInt16(v))
            i += 2
        } else if b & 0xF0 == 0xE0 {
            guard i + 2 < bytes.count else { throw fail("truncated 3-byte sequence") }
            let c = bytes[i + 1], d = bytes[i + 2]
            guard c & 0xC0 == 0x80 && d & 0xC0 == 0x80 else { throw fail("bad continuation byte") }
            let v = (UInt32(b & 0x0F) << 12) | (UInt32(c & 0x3F) << 6) | UInt32(d & 0x3F)
            units.append(UInt16(v))
            i += 3
        } else {
            throw fail("bad lead byte 0x\(String(b, radix: 16))")
        }
    }
    return runtimeUTF8(units)
}

func decodeModifiedUTF8(_ bytes: [UInt8], source: String, offset: Int) throws -> String {
    stringFromRuntimeUTF8(try decodeModifiedUTF8Bytes(bytes, source: source, offset: offset))
}

private func runtimeUTF8(_ units: [UInt16]) -> [UInt8] {
    var out: [UInt8] = []
    out.reserveCapacity(units.count)
    var i = 0
    while i < units.count {
        let unit = units[i]
        var cp = UInt32(unit)
        if unit >= 0xD800 && unit <= 0xDBFF && i + 1 < units.count {
            let low = units[i + 1]
            if low >= 0xDC00 && low <= 0xDFFF {
                cp = 0x10000 + ((UInt32(unit) - 0xD800) << 10) + (UInt32(low) - 0xDC00)
                i += 1
            }
        }
        appendRuntimeUTF8(cp, to: &out)
        i += 1
    }
    return out
}

private func appendRuntimeUTF8(_ cp: UInt32, to out: inout [UInt8]) {
    if cp < 0x80 {
        out.append(UInt8(cp))
    } else if cp < 0x800 {
        out.append(UInt8(0xC0 | (cp >> 6)))
        out.append(UInt8(0x80 | (cp & 0x3F)))
    } else if cp < 0x10000 {
        out.append(UInt8(0xE0 | (cp >> 12)))
        out.append(UInt8(0x80 | ((cp >> 6) & 0x3F)))
        out.append(UInt8(0x80 | (cp & 0x3F)))
    } else {
        out.append(UInt8(0xF0 | (cp >> 18)))
        out.append(UInt8(0x80 | ((cp >> 12) & 0x3F)))
        out.append(UInt8(0x80 | ((cp >> 6) & 0x3F)))
        out.append(UInt8(0x80 | (cp & 0x3F)))
    }
}

/// Swift String view of runtime bytes. Unpaired surrogates become U+FFFD.
func stringFromRuntimeUTF8(_ bytes: [UInt8]) -> String {
    if bytes.allSatisfy({ $0 < 0x80 }) {
        return String(decoding: bytes, as: UTF8.self)
    }
    var scalars: [UnicodeScalar] = []
    scalars.reserveCapacity(bytes.count)
    var i = 0
    while i < bytes.count {
        let b = bytes[i]
        let need: Int
        if b & 0x80 == 0 {
            need = 1
        } else if b & 0xE0 == 0xC0 {
            need = 2
        } else if b & 0xF0 == 0xE0 {
            need = 3
        } else if b & 0xF8 == 0xF0 {
            need = 4
        } else {
            need = 1
        }
        if i + need > bytes.count {
            scalars.append(UnicodeScalar(0xFFFD)!)
            break
        }
        let cp: UInt32
        switch need {
        case 2:
            cp = (UInt32(b & 0x1F) << 6) | UInt32(bytes[i + 1] & 0x3F)
        case 3:
            cp = (UInt32(b & 0x0F) << 12) | (UInt32(bytes[i + 1] & 0x3F) << 6) | UInt32(bytes[i + 2] & 0x3F)
        case 4:
            cp = (UInt32(b & 0x07) << 18) | (UInt32(bytes[i + 1] & 0x3F) << 12)
                | (UInt32(bytes[i + 2] & 0x3F) << 6) | UInt32(bytes[i + 3] & 0x3F)
        default:
            cp = UInt32(b)
        }
        scalars.append(UnicodeScalar(cp) ?? UnicodeScalar(0xFFFD)!)
        i += need
    }
    return String(String.UnicodeScalarView(scalars))
}
