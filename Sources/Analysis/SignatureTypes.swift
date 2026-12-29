import ClassFile

/// A member class keeps its enclosing type, including the owner's arguments.
public indirect enum SignatureType: Hashable, Sendable {
    case primitive(Character)
    case named(String, arguments: [SignatureType], owner: SignatureType?)
    case variable(String)
    case array(SignatureType)
    case extends(SignatureType)
    case supertype(SignatureType)
    case wildcard

    public func substituting(_ bindings: [String: SignatureType]) -> SignatureType {
        switch self {
        case .variable(let name): return bindings[name] ?? self
        case .named(let name, let arguments, let owner):
            return .named(name, arguments: arguments.map { $0.substituting(bindings) },
                owner: owner?.substituting(bindings))
        case .array(let element): return .array(element.substituting(bindings))
        case .extends(let bound): return .extends(bound.substituting(bindings))
        case .supertype(let bound): return .supertype(bound.substituting(bindings))
        case .primitive, .wildcard: return self
        }
    }

    public var erasedDescriptor: String? {
        switch self {
        case .primitive(let code): return String(code)
        case .named(let name, _, _): return "L\(name);"
        case .array(let element): return element.erasedDescriptor.map { "[" + $0 }
        case .extends(let bound): return bound.erasedDescriptor
        case .supertype, .wildcard: return "Ljava/lang/Object;"
        case .variable: return nil
        }
    }
}

public struct GenericSignature: Sendable {
    public struct Parameter: Sendable {
        public let name: String
        public let bounds: [SignatureType]
    }
    public let parameters: [Parameter]
    /// Class supertypes, a field type, or method arguments in declaration order.
    public let types: [SignatureType]
    public let result: SignatureType?
    public let thrown: [SignatureType]

    public init?(_ text: String) {
        var parser = SignatureParser(text)
        guard let signature = parser.parse() else { return nil }
        self = signature
    }

    fileprivate init(parameters: [Parameter], types: [SignatureType], result: SignatureType?, thrown: [SignatureType]) {
        self.parameters = parameters
        self.types = types
        self.result = result
        self.thrown = thrown
    }

    public func bindings(for arguments: [SignatureType]) -> [String: SignatureType] {
        Dictionary(zip(parameters.map(\.name), arguments), uniquingKeysWith: { first, _ in first })
    }

    public func substituting(_ bindings: [String: SignatureType]) -> GenericSignature {
        var visible = bindings
        for parameter in parameters { visible.removeValue(forKey: parameter.name) }
        return GenericSignature(
            parameters: parameters.map { Parameter(name: $0.name, bounds: $0.bounds.map { $0.substituting(visible) }) },
            types: types.map { $0.substituting(visible) }, result: result?.substituting(visible),
            thrown: thrown.map { $0.substituting(visible) })
    }
}

/// The classes that a generic signature names (JVMS §4.7.9.1), with slashes.
/// The name of a member class can come in parts, after the type arguments of
/// the class around it.
public func classesInSignature(_ signature: String) -> [String] {
    var parser = SignatureParser(signature)
    _ = parser.parse()
    return parser.found
}

private struct SignatureParser {
    private let bytes: [UInt8]
    private var at = 0
    var found: [String] = []

    init(_ text: String) { bytes = Array(text.utf8) }

    private var next: UInt8? { at < bytes.count ? bytes[at] : nil }

    private mutating func skip(_ byte: Character) -> Bool {
        guard next == byte.asciiValue else { return false }
        at += 1
        return true
    }

    private mutating func name(until stops: String) -> String? {
        let start = at
        while let byte = next, !stops.utf8.contains(byte) { at += 1 }
        guard at > start, next != nil else { return nil }
        return String(decoding: bytes[start ..< at], as: UTF8.self)
    }

    mutating func parse() -> GenericSignature? {
        var parameters: [GenericSignature.Parameter] = []
        if skip("<") {
            while !skip(">") {
                guard let key = name(until: ":"), skip(":") else { return nil }
                var bounds: [SignatureType] = []
                if let byte = next, "LT[".utf8.contains(byte) {
                    guard let bound = type() else { return nil }
                    bounds.append(bound)
                }
                while skip(":") {
                    guard let bound = type() else { return nil }
                    bounds.append(bound)
                }
                parameters.append(.init(name: key, bounds: bounds))
            }
        }
        let method = skip("(")
        var types: [SignatureType] = []
        while next != nil, !(method && skip(")")) {
            guard let value = type() else { return nil }
            types.append(value)
        }
        var result: SignatureType?
        var thrown: [SignatureType] = []
        if method {
            guard let value = type() else { return nil }
            result = value
            while skip("^") {
                guard let exception = type() else { return nil }
                thrown.append(exception)
            }
        }
        guard next == nil, method || !types.isEmpty else { return nil }
        return GenericSignature(parameters: parameters, types: types, result: result, thrown: thrown)
    }

    private mutating func type(depth: Int = 0) -> SignatureType? {
        guard depth < 256, let byte = next else { return nil }
        at += 1
        switch Character(UnicodeScalar(byte)) {
        case "[": return type(depth: depth + 1).map(SignatureType.array)
        case "+": return type(depth: depth + 1).map(SignatureType.extends)
        case "-": return type(depth: depth + 1).map(SignatureType.supertype)
        case "*": return .wildcard
        case "T":
            guard let key = name(until: ";"), skip(";") else { return nil }
            return .variable(key)
        case "L":
            var binary = ""
            var owner: SignatureType?
            var nesting = depth
            while true {
                guard let part = name(until: ";<.") else { return nil }
                binary += part
                var arguments: [SignatureType] = []
                if skip("<") {
                    while !skip(">") {
                        guard let argument = type(depth: depth + 1) else {
                            found.append(binary)
                            return nil
                        }
                        arguments.append(argument)
                    }
                }
                found.append(binary)
                let value = SignatureType.named(binary, arguments: arguments, owner: owner)
                if skip(";") { return value }
                guard skip("."), nesting < 256 else { return nil }
                nesting += 1
                owner = value
                binary += "$"
            }
        case "B", "C", "D", "F", "I", "J", "S", "Z", "V": return .primitive(Character(UnicodeScalar(byte)))
        default: return nil
        }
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
    public func genericSignature(in attributes: [AttributeInfo], descriptor: String) -> GenericSignature? {
        guard attributes.contains(where: { $0.name == "Signature" }) else { return GenericSignature(descriptor) }
        return signature(in: attributes).flatMap(GenericSignature.init)
    }

    public var genericSupertypes: GenericSignature? {
        let parents = [superClass].compactMap { $0 } + interfaces
        return genericSignature(in: attributes, descriptor: parents.map { "L\($0);" }.joined())
    }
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
