import ClassFile

/// The classes that a generic signature names (JVMS §4.7.9.1), with slashes.
/// The name of a member class can come in parts, after the type arguments of
/// the class around it.
public func classesInSignature(_ signature: String) -> [String] {
    var parser = SignatureParser(Array(signature.utf8))
    parser.readAll()
    return parser.found
}

private struct SignatureParser {
    private let bytes: [UInt8]
    private var at = 0
    var found: [String] = []

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    private var next: UInt8? { at < bytes.count ? bytes[at] : nil }

    private mutating func skip(_ byte: Character) -> Bool {
        guard next == byte.asciiValue else { return false }
        at += 1
        return true
    }

    mutating func readAll() {
        if skip("<") { readParameters() }
        while let byte = next {
            // The brackets around the parameters of a method, and `^`.
            if "()^".utf8.contains(byte) { at += 1 } else { readType() }
        }
    }

    /// `T:Ljava/lang/Object;U::Ljava/lang/Runnable;>`
    private mutating func readParameters() {
        while next != nil, !skip(">") {
            while let byte = next, byte != UInt8(ascii: ":") { _ = byte; at += 1 }
            while skip(":") {
                if next != UInt8(ascii: ":") { readType() }
            }
        }
    }

    private mutating func readType() {
        guard let byte = next else { return }
        at += 1
        switch byte {
        case UInt8(ascii: "["): readType()
        case UInt8(ascii: "T"): _ = readName()
        case UInt8(ascii: "L"): readClass()
        // A primitive type, `void` or the start of a wildcard.
        case UInt8(ascii: "+"), UInt8(ascii: "-"): readType()
        default: break
        }
    }

    /// Reads up to one of `;<.` and that character.
    private mutating func readName() -> (text: String, end: UInt8) {
        let start = at
        while let byte = next, !";<.".utf8.contains(byte) { _ = byte; at += 1 }
        let text = String(decoding: bytes[start ..< at], as: UTF8.self)
        let end = next ?? UInt8(ascii: ";")
        at += 1
        return (text, end)
    }

    private mutating func readClass() {
        var name = ""
        while true {
            let part = readName()
            name += part.text
            var end = part.end
            if end == UInt8(ascii: "<") {
                while next != nil, !skip(">") { readType() }
                end = next ?? UInt8(ascii: ";")
                at += 1
            }
            guard end == UInt8(ascii: ".") else { break }
            found.append(name)
            name += "$"
        }
        found.append(name)
    }
}

/// The types in the generic signature of a method as Java writes them, those of
/// the parameters and then the result. That of a field has one.
public func javaTypes(inSignature signature: String) -> [String] {
    var text = Substring(signature)
    if text.first == "<" {
        // The type parameters, with their bounds.
        var depth = 0
        repeat {
            let next = text.removeFirst()
            depth += next == "<" ? 1 : next == ">" ? -1 : 0
        } while depth > 0 && !text.isEmpty
    }
    var types: [String] = []
    while let next = text.first, next != "^" {
        if "()".contains(next) { text.removeFirst() } else { types.append(readJavaType(&text)) }
    }
    return types
}

private func readJavaType(_ text: inout Substring) -> String {
    switch text.popFirst() {
    case "[": return readJavaType(&text) + "[]"
    case "+": return "? extends " + readJavaType(&text)
    case "-": return "? super " + readJavaType(&text)
    case "*": return "?"
    case "T":
        let name = text.prefix { $0 != ";" }
        text = text.dropFirst(name.count + 1)
        return String(name)
    case "L":
        var name = ""
        while let next = text.popFirst(), next != ";" {
            guard next == "<" else {
                name.append("/$".contains(next) ? "." : next)
                continue
            }
            var arguments: [String] = []
            while let next = text.first, next != ">" { arguments.append(readJavaType(&text)) }
            text = text.dropFirst()
            name += "<\(arguments.joined(separator: ", "))>"
        }
        return name.hasPrefix("java.lang.") && !name.dropFirst(10).prefix { $0 != "<" }.contains(".") ? String(name.dropFirst(10)) : name
    case "Z": return "boolean"
    case "B": return "byte"
    case "C": return "char"
    case "S": return "short"
    case "I": return "int"
    case "J": return "long"
    case "F": return "float"
    case "D": return "double"
    default: return "void"
    }
}

extension ClassFile {
    /// The classes in its generic signature, and in those of its members.
    func classesInSignatures(ofMembers: Bool) -> [String] {
        let parts = [attributes] + (ofMembers ? fields.map(\.attributes) + methods.map(\.attributes) : [])
        var names: [String] = []
        var seen = Set<String>()
        for case let signature? in parts.map({ self.signature(in: $0) }) {
            for name in classesInSignature(signature) where seen.insert(name).inserted { names.append(name) }
        }
        return names
    }

    /// The generic signature of a member, if it has one.
    public func signature(in attributes: [AttributeInfo]) -> String? {
        guard let data = attributes.first(where: { $0.name == "Signature" })?.data, data.count == 2 else { return nil }
        let bytes = [UInt8](data)
        return try? pool.utf8(at: Int(bytes[0]) << 8 | Int(bytes[1]), source: thisClass)
    }
}
