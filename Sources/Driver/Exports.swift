import Analysis
import ClassFile
import Foundation

/// What the methods of a library for Swift take and return. Java has no
/// unsigned types but `char`, and Swift has the same sizes.
enum ExportedType: Equatable, Sendable {
    case boolean, byte, char, short, int, long, float, double
    case string
    case bytes

    /// The type with this descriptor, or nil if Swift can't have it yet.
    init?(descriptor: String) {
        switch descriptor {
        case "Z": self = .boolean
        case "B": self = .byte
        case "C": self = .char
        case "S": self = .short
        case "I": self = .int
        case "J": self = .long
        case "F": self = .float
        case "D": self = .double
        case "Ljava/lang/String;": self = .string
        case "[B": self = .bytes
        default: return nil
        }
    }

    /// Objects are copied, and can be null.
    var isObject: Bool { self == .string || self == .bytes }

    var java: String {
        switch self {
        case .string: "String"
        case .bytes: "byte[]"
        default: "\(self)"
        }
    }

    var swift: String {
        switch self {
        case .boolean: "Bool"
        case .byte: "Int8"
        case .char: "UInt16"
        case .short: "Int16"
        case .int: "Int32"
        case .long: "Int64"
        case .float: "Float"
        case .double: "Double"
        case .string: "String"
        case .bytes: "Data"
        }
    }

    /// In the header. Objects have two parts there.
    var c: String {
        switch self {
        case .boolean: "bool"
        case .byte: "int8_t"
        case .char: "uint16_t"
        case .short: "int16_t"
        case .int: "int32_t"
        case .long: "int64_t"
        case .float: "float"
        case .double: "double"
        case .string, .bytes: "const uint8_t *"
        }
    }

    /// In a compiled method, which has the bits of a floating-point number.
    var compiled: String {
        switch self {
        case .boolean, .byte, .char, .short, .int, .float: "int32_t"
        case .long, .double: "int64_t"
        case .string, .bytes: "void *"
        }
    }
}

/// A Java method that Swift can call.
struct ExportedMethod: Sendable {
    var ref: MethodRef
    var parameters: [(name: String, type: ExportedType)]
    /// Nil for void.
    var returns: ExportedType?
    /// The name in the C header, which is unique there.
    var cName = ""
    /// The names in Swift: an enum for the class, and a static method.
    var swiftType = ""

    /// As Java writes it, for comments.
    var signature: String {
        let list = parameters.map { "\($0.type.java) \($0.name)" }.joined(separator: ", ")
        return "\(returns?.java ?? "void") \(dotted(ref.className)).\(ref.name)(\(list))"
    }
}

/// The methods that `--export` names, in the order of the options. An option
/// is a class, for its public static methods with types that Swift can have,
/// or a method of one, with its descriptor if not all of its overloads are
/// meant. `find` gives a class of the inputs.
func exportedMethods(
    _ options: [String], module: String, find: (String) throws -> ClassFile?
) throws -> (methods: [ExportedMethod], skipped: [String]) {
    var methods: [ExportedMethod] = []
    var skipped: [String] = []
    var seen = Set<MethodRef>()
    for option in options {
        let descriptor = option.firstIndex(of: "(").map { String(option[$0...]) }
        let name = String(option.prefix { $0 != "(" }).replacingOccurrences(of: ".", with: "/")
        var wantedMethod: String?
        var classFile = descriptor == nil ? try find(name) : nil
        if classFile == nil, let slash = name.lastIndex(of: "/") {
            wantedMethod = String(name[name.index(after: slash)...])
            classFile = try find(String(name[..<slash]))
        }
        guard let classFile, !isPlatformClassName(classFile.thisClass) else {
            throw BuildError.io("--export \(option): the inputs have no such class or method")
        }
        var problems: [String] = []
        var found = 0
        for method in classFile.methods where wantedMethod.map({ $0 == method.name }) ?? !method.isInitializer {
            if let descriptor, descriptor != method.descriptor { continue }
            // Public and static. Methods of the compiler's own only count by name.
            let isPublicStatic = method.accessFlags & 0x0009 == 0x0009
            if wantedMethod == nil, !isPublicStatic || method.accessFlags & 0x1000 != 0 { continue }
            switch exportedMethod(method, of: classFile, isPublicStatic: isPublicStatic) {
            case .success(let exported):
                found += 1
                if seen.insert(exported.ref).inserted { methods.append(exported) }
            case .failure(let problem):
                problems.append(problem.text)
            }
        }
        if found == 0 {
            throw BuildError.io((["--export \(option): nothing there can be exported"] + problems).joined(separator: "\n    "))
        }
        skipped += problems
    }
    nameExports(&methods, module: module)
    return (methods, skipped)
}

private struct ExportProblem: Error { var text: String }

extension MethodInfo {
    fileprivate var isInitializer: Bool { name == "<init>" || name == "<clinit>" }
}

private func exportedMethod(
    _ method: MethodInfo, of classFile: ClassFile, isPublicStatic: Bool
) -> Result<ExportedMethod, ExportProblem> {
    let types = descriptorTypes(method.descriptor)
    let title = "\(dotted(classFile.thisClass)).\(method.name)(\(types.parameters.map(javaTypeName).joined(separator: ", ")))"
    guard isPublicStatic else {
        return .failure(ExportProblem(text: "\(title) is not public and static"))
    }
    guard method.code != nil else {
        return .failure(ExportProblem(text: "\(title) is native"))
    }
    for type in types.parameters + (types.returns == "V" ? [] : [types.returns])
    where ExportedType(descriptor: type) == nil {
        return .failure(ExportProblem(text: "\(title): Swift can't have \(javaTypeName(type)) yet"))
    }
    let names = parameterNames(of: method, count: types.parameters.count, types: types.parameters, in: classFile)
    return .success(ExportedMethod(
        ref: MethodRef(className: classFile.thisClass, name: method.name, descriptor: method.descriptor),
        parameters: zip(names, types.parameters).map { ($0, ExportedType(descriptor: $1)!) },
        returns: ExportedType(descriptor: types.returns)))
}

/// The descriptors of the parameters and of the result.
private func descriptorTypes(_ descriptor: String) -> (parameters: [String], returns: String) {
    var parameters: [String] = []
    var current = ""
    var rest = descriptor.dropFirst()
    while let first = rest.first, first != ")" {
        rest = rest.dropFirst()
        current.append(first)
        if first == "[" { continue }
        if first == "L" {
            let end = rest.firstIndex(of: ";") ?? rest.endIndex
            current += rest[..<end] + ";"
            rest = rest[end...].dropFirst()
        }
        parameters.append(current)
        current = ""
    }
    return (parameters, String(rest.dropFirst()))
}

/// `java.util.List` for `Ljava/util/List;`.
private func javaTypeName(_ descriptor: String) -> String {
    if descriptor.hasPrefix("[") { return javaTypeName(String(descriptor.dropFirst())) + "[]" }
    if descriptor.hasPrefix("L") { return dotted(String(descriptor.dropFirst().dropLast())) }
    return ExportedType(descriptor: descriptor)?.java ?? "void"
}

/// From the class file, which has them after `javac -parameters` or `-g`.
private func parameterNames(of method: MethodInfo, count: Int, types: [String], in classFile: ClassFile) -> [String] {
    var names = (0 ..< count).map { "arg\($0)" }
    if let known = try? methodParameters(of: method, pool: classFile.pool, source: classFile.thisClass),
        known.count == count, known.allSatisfy({ $0.name != nil })
    {
        names = known.map { $0.name! }
    } else if let table = method.code?.attributes.first(where: { $0.name == "LocalVariableTable" }) {
        let bytes = [UInt8](table.data)
        func u16(_ at: Int) -> Int { Int(bytes[at]) << 8 | Int(bytes[at + 1]) }
        // A count, then start_pc, length, name, descriptor and slot of each.
        // The parameters are there from the first instruction on.
        var named: [Int: String] = [:]
        var at = 2
        while at + 10 <= bytes.count {
            if u16(at) == 0 {
                named[u16(at + 8)] = try? classFile.pool.utf8(at: u16(at + 4), source: classFile.thisClass)
            }
            at += 10
        }
        var slot = 0
        for (index, type) in types.enumerated() {
            if let name = named[slot] { names[index] = name }
            slot += type == "J" || type == "D" ? 2 : 1
        }
    }
    return names.map(swiftIdentifier)
}

/// The name as it is, unless Swift can't have it: Java and Kotlin allow `$`.
func swiftIdentifier(_ name: String) -> String {
    name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" } ? name : identifier(name)
}

/// Letters, digits and underscores of ASCII, not with a digit first.
func identifier(_ name: String) -> String {
    let text = String(name.unicodeScalars.map { scalar in
        scalar.isASCII && scalar.properties.isAlphabetic || ("0" ... "9").contains(scalar) || scalar == "_"
            ? Character(scalar) : "_"
    })
    return text.first.map { $0.isNumber ? "_" + text : text } ?? "_"
}

/// Names that the generated Swift needs for something else.
private let takenSwiftNames: Set<String> = [
    "Any", "Bool", "Character", "CustomStringConvertible", "Data", "Double", "Error", "Float", "Int", "Int16", "Int32",
    "Int64", "Int8", "JavaException", "LocalizedError", "Protocol", "Self", "Sendable", "String", "Type", "UInt16",
    "UInt8", "UnsafeBufferPointer", "UnsafeMutablePointer", "UnsafePointer", "Void",
]

private func nameExports(_ methods: inout [ExportedMethod], module: String) {
    // `com.example.Text` is `Text`, or `com_example_Text` where that is taken.
    var owners: [String: Set<String>] = [:]
    func simpleName(_ className: String) -> String {
        identifier(className.split(separator: "/").last.map(String.init) ?? className)
    }
    for method in methods { owners[simpleName(method.ref.className), default: []].insert(method.ref.className) }
    var used = Set<String>()
    for index in methods.indices {
        let ref = methods[index].ref
        let simple = simpleName(ref.className)
        methods[index].swiftType = owners[simple]!.count > 1 || takenSwiftNames.contains(simple)
            ? identifier(ref.className) : simple
        let overloads = methods.filter { $0.ref.className == ref.className && $0.ref.name == ref.name }.count
        var name = "C\(module)_\(methods[index].swiftType)_\(identifier(ref.name))"
        if overloads > 1 {
            name += methods[index].parameters.map { "_" + identifier($0.type.java.replacingOccurrences(of: "[]", with: "s")) }.joined()
        }
        while !used.insert(name).inserted { name += "_" }
        methods[index].cName = name
    }
}
