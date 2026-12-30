import Foundation
import BuildSupport

/// The name as it is, unless Swift can't have it: Java and Kotlin allow `$`.
public func swiftIdentifier(_ name: String) -> String {
    name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" } ? name : identifier(name)
}

/// Letters, digits and underscores of ASCII, not with a digit first.
public func identifier(_ name: String) -> String {
    let text = String(name.unicodeScalars.map { scalar in
        scalar.isASCII && scalar.properties.isAlphabetic || ("0" ... "9").contains(scalar) || scalar == "_"
            ? Character(scalar) : "_"
    })
    return text.first.map { $0.isNumber ? "_" + text : text } ?? "_"
}

let swiftKeywords: Set<String> = [
    "Any", "Self", "Type", "Protocol", "as", "associatedtype", "break", "case", "catch", "class", "continue", "default",
    "defer", "deinit", "do", "else", "enum", "extension", "fallthrough", "false", "fileprivate", "for", "func", "guard",
    "if", "import", "in", "init", "inout", "internal", "is", "let", "nil", "operator", "precedencegroup", "private",
    "protocol", "public", "repeat", "rethrows", "return", "self", "static", "struct", "subscript", "super", "switch",
    "throw", "throws", "true", "try", "typealias", "var", "where", "while",
]

public func swiftName(_ name: String) -> String { swiftKeywords.contains(name) ? "`\(name)`" : name }

/// Names that the generated Swift uses, so that no type within another one can
/// have them.
private let usedSwiftNames: Set<String> = [
    "Any", "Array", "Bool", "Character", "CustomStringConvertible", "Data", "Dictionary", "Double", "Error", "Float",
    "Hashable", "Hasher", "Int", "Int16", "Int32", "Int64", "Int8", "JavaException", "JavaObject", "JavaValue",
    "LocalizedError", "Protocol", "Self", "Sendable", "Set", "String", "Swift", "Type", "UInt16", "UInt8",
    "UnsafeBufferPointer", "UnsafeMutablePointer", "UnsafePointer", "Void",
]

/// Those, and other types of Swift and Foundation that most apps use. A type
/// of a library with the same name would hide them.
private let takenSwiftNames: Set<String> = usedSwiftNames.union([
    "Actor", "AnyClass", "AnyObject", "ArraySlice", "AsyncSequence", "AsyncStream", "AttributedString", "Bundle",
    "ByteBuffer", "Calendar", "CaseIterable", "CharacterSet", "Clock", "Codable", "Collection", "Comparable", "Date",
    "DateComponents", "DateFormatter", "DateInterval", "Decimal", "Decodable", "Decoder", "DispatchQueue", "Duration",
    "Encodable", "Encoder", "Equatable", "FileHandle", "FileManager", "Formatter", "Host", "ID", "Identifiable",
    "IndexPath", "IndexSet", "InputStream", "Iterator", "IteratorProtocol", "JSONDecoder", "JSONEncoder", "Key", "KeyPath",
    "Locale", "MainActor", "Measurement", "Mirror", "Never", "Notification", "NotificationCenter", "Numeric", "Operation",
    "OperationQueue", "Optional", "OptionSet", "OutputStream", "Pipe", "Port", "Process", "ProcessInfo", "Progress",
    "Range", "RawRepresentable", "Regex", "Result", "RunLoop", "Scanner", "Sequence", "SetAlgebra", "Slice", "Stream",
    "StringProtocol", "Substring", "Task", "TaskGroup", "Thread", "TimeInterval", "TimeZone", "Timer", "UInt", "UInt32",
    "UInt64", "URL", "URLComponents", "URLRequest", "URLResponse", "URLSession", "UUID", "Unicode", "Unit", "UserDefaults",
])

/// Gives the types their names in Swift, and the functions theirs in C.
func nameExports(_ api: inout ExportedAPI, module: String, isPlatform: (String) -> Bool, enclosing: (String) -> String?) {
    // `com.example.Text` is `Text`. If Swift has a type with this name, or if
    // it is a class of the JDK, `JavaText`. `com_example_Text` if there are two.
    var outer: [String: String] = [:]
    for type in api.classes {
        if let name = enclosing(type.name), api.find(name) != nil { outer[type.name] = name }
    }
    func simpleName(_ name: String) -> String {
        let last = name.split(separator: "/").last.map(String.init) ?? name
        if let around = outer[name], name.hasPrefix(around + "$") { return identifier(String(name.dropFirst(around.count + 1))) }
        return identifier(last)
    }
    var candidates: [String: [String]] = [:]
    for type in api.classes where outer[type.name] == nil {
        let simple = simpleName(type.name)
        let needsPrefix = isPlatform(type.name) || takenSwiftNames.contains(simple)
        candidates[needsPrefix ? "Java" + simple : simple, default: []].append(type.name)
    }
    var paths: [String: [String]] = [:]
    for (candidate, names) in candidates {
        for name in names {
            paths[name] = [names.count > 1 || usedSwiftNames.contains(candidate) ? identifier(name) : candidate]
        }
    }
    func path(_ name: String) -> [String] {
        if let known = paths[name] { return known }
        let simple = simpleName(name)
        paths[name] = path(outer[name]!) + [usedSwiftNames.contains(simple) ? simple + "_" : simple]
        return paths[name]!
    }
    for index in api.classes.indices { api.classes[index].path = path(api.classes[index].name) }
    var taken = Set(api.classes.filter { $0.path.count == 1 }.map { $0.path[0] })
    for index in api.classes.indices where api.classes[index].isInterface {
        var name = api.classes[index].path.joined(separator: "_") + "Protocol"
        while !taken.insert(name).inserted { name += "_" }
        api.classes[index].protocolName = name
    }

    let types = Dictionary(uniqueKeysWithValues: api.classes.map { ($0.name, $0.path.joined(separator: "_")) })
    func stem(_ method: ExportedMethod) -> String {
        let type = method.kind == .support ? "object" : types[method.owner]!
        let member = switch method.kind {
        case .constructor: "new"
        case .getter: "get_" + identifier(method.ref.name)
        case .setter: "set_" + identifier(method.ref.name)
        default: identifier(method.ref.name)
        }
        return "C\(module)_\(type)_\(member)"
    }
    var overloads: [String: Int] = [:]
    for method in api.methods { overloads[stem(method), default: 0] += 1 }
    var used = Set<String>()
    for index in api.methods.indices {
        let method = api.methods[index]
        var name = stem(method)
        if overloads[name]! > 1 {
            name += method.parameters.map { parameter in
                let type = parameter.type.java.replacingOccurrences(of: "[]", with: "s")
                return "_" + identifier(type.components(separatedBy: ".").last!)
            }.joined()
        }
        while !used.insert(name).inserted { name += "_" }
        api.methods[index].cName = name
    }
}
