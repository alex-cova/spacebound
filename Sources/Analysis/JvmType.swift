import Foundation

/// JVM verification types, descriptor parsing, and the join lattice
/// used when control-flow paths merge.
public indirect enum JvmType: Hashable, Sendable {
    /// byte, short, char, boolean, and int: one slot, one verification type.
    case int
    case float
    case long
    case double
    /// The null reference: assignable to every reference type.
    case null
    /// A class or interface, by binary name (`java/lang/String`).
    case object(String)
    /// An array type with flattened dimensions; the element is never `.array`.
    case array(JvmType, dimensions: Int)

    public var isCategory2: Bool {
        self == .long || self == .double
    }

    public var isReference: Bool {
        switch self {
        case .null, .object, .array: return true
        case .int, .float, .long, .double: return false
        }
    }
}

/// A parsed method descriptor: parameter types plus return type
/// (nil means void).
public struct ParsedMethodDescriptor: Sendable {
    public let parameters: [JvmType]
    public let returns: JvmType?
}

public func parseFieldDescriptor(_ descriptor: String) throws -> JvmType {
    var parser = DescriptorCursor(descriptor)
    guard let type = try parser.fieldType(), parser.rest == "" else {
        throw malformedDescriptor(descriptor)
    }
    return type
}

private final class DescriptorCache: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: ParsedMethodDescriptor] = [:]

    func get(_ descriptor: String) -> ParsedMethodDescriptor? {
        lock.lock()
        defer { lock.unlock() }
        return values[descriptor]
    }

    func put(_ descriptor: String, _ parsed: ParsedMethodDescriptor) {
        lock.lock()
        values[descriptor] = parsed
        lock.unlock()
    }
}

private let methodDescriptorCache = DescriptorCache()

public func parseMethodDescriptor(_ descriptor: String) throws -> ParsedMethodDescriptor {
    if let cached = methodDescriptorCache.get(descriptor) { return cached }
    var parser = DescriptorCursor(descriptor)
    guard parser.consume("(") else {
        throw malformedDescriptor(descriptor)
    }
    var parameters: [JvmType] = []
    while !parser.consume(")") {
        guard let type = try parser.fieldType() else {
            throw malformedDescriptor(descriptor)
        }
        parameters.append(type)
    }
    let parsed: ParsedMethodDescriptor
    if parser.consume("V"), parser.rest == "" {
        parsed = ParsedMethodDescriptor(parameters: parameters, returns: nil)
    } else {
        guard let returns = try parser.fieldType(), parser.rest == "" else {
            throw malformedDescriptor(descriptor)
        }
        parsed = ParsedMethodDescriptor(parameters: parameters, returns: returns)
    }
    methodDescriptorCache.put(descriptor, parsed)
    return parsed
}

private func malformedDescriptor(_ descriptor: String) -> UnsupportedDiagnostic {
    UnsupportedDiagnostic(
        context: MethodContext(className: "", methodName: "", descriptor: descriptor),
        offset: nil, message: "malformed descriptor `\(descriptor)`")
}

private struct DescriptorCursor {
    var rest: Substring

    init(_ descriptor: String) {
        rest = descriptor[...]
    }

    mutating func consume(_ prefix: String) -> Bool {
        guard rest.hasPrefix(prefix) else { return false }
        rest = rest.dropFirst(prefix.count)
        return true
    }

    mutating func fieldType() throws -> JvmType? {
        guard let first = rest.first else { return nil }
        rest = rest.dropFirst()
        switch first {
        case "B", "C", "S", "Z", "I": return .int
        case "F": return .float
        case "J": return .long
        case "D": return .double
        case "L":
            guard let end = rest.firstIndex(of: ";") else {
                throw malformedDescriptor(String(rest))
            }
            let name = String(rest[..<end])
            rest = rest[rest.index(after: end)...]
            return .object(name)
        case "[":
            var dimensions = 1
            while consume("[") {
                dimensions += 1
            }
            guard let element = try fieldType(), element != .null else {
                throw malformedDescriptor(String(rest))
            }
            if case .array(let inner, let innerDims) = element {
                return .array(inner, dimensions: dimensions + innerDims)
            }
            return .array(element, dimensions: dimensions)
        default:
            return nil
        }
    }
}
