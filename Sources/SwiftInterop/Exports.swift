import Analysis
import ClassFile
import Foundation
import BuildSupport

/// What the members of a library for Swift take and return. Java has no
/// unsigned types but `char`, and Swift has the same sizes.
public indirect enum ExportedType: Hashable, Sendable {
    case boolean, byte, char, short, int, long, float, double
    case string
    /// `Integer` and the like, with the primitive type.
    case box(ExportedType)
    /// An array of a primitive type.
    case numbers(ExportedType)
    /// An array of anything else.
    case array(ExportedType)
    /// Any other class or interface, by its binary name.
    case object(String)

    /// Nil for void.
    init?(descriptor: String) {
        switch descriptor.first {
        case "Z": self = .boolean
        case "B": self = .byte
        case "C": self = .char
        case "S": self = .short
        case "I": self = .int
        case "J": self = .long
        case "F": self = .float
        case "D": self = .double
        case "[":
            guard let element = ExportedType(descriptor: String(descriptor.dropFirst())) else { return nil }
            self = element.isPrimitive ? .numbers(element) : .array(element)
        case "L":
            let name = String(descriptor.dropFirst().dropLast())
            if name == "java/lang/String" {
                self = .string
            } else if let primitive = Self.boxes[name] {
                self = .box(primitive)
            } else {
                self = .object(name)
            }
        default: return nil
        }
    }

    public static let boxes: [String: ExportedType] = [
        "java/lang/Boolean": .boolean, "java/lang/Byte": .byte, "java/lang/Character": .char,
        "java/lang/Short": .short, "java/lang/Integer": .int, "java/lang/Long": .long, "java/lang/Float": .float,
        "java/lang/Double": .double,
    ]

    public static let anyObject = ExportedType.object("java/lang/Object")

    public var descriptor: String {
        switch self {
        case .boolean: "Z"
        case .byte: "B"
        case .char: "C"
        case .short: "S"
        case .int: "I"
        case .long: "J"
        case .float: "F"
        case .double: "D"
        case .string: "Ljava/lang/String;"
        case .box(let primitive): "L\(Self.boxes.first { $0.value == primitive }!.key);"
        case .numbers(let element), .array(let element): "[" + element.descriptor
        case .object(let name): "L\(name);"
        }
    }

    public var isPrimitive: Bool {
        switch self {
        case .boolean, .byte, .char, .short, .int, .long, .float, .double: true
        default: false
        }
    }

    /// The class or interface in it, if Swift has a type of its own for that.
    public var className: String? {
        switch self {
        case .array(let element): element.className
        case .object(let name) where name != "java/lang/Object": name
        default: nil
        }
    }

    /// Whether Swift has it as a reference to an object, and not a copy.
    public var isReference: Bool {
        switch self {
        case .box, .array, .object: true
        default: false
        }
    }

    public var java: String {
        switch self {
        case .string: "String"
        case .box: dotted(String(descriptor.dropFirst().dropLast())).components(separatedBy: ".").last!
        case .numbers(let element), .array(let element): element.java + "[]"
        case .object("java/lang/Object"): "Object"
        case .object(let name): dotted(name)
        default: "\(self)"
        }
    }

    /// A primitive type in the header.
    public var c: String {
        switch self {
        case .boolean: "bool"
        case .byte: "int8_t"
        case .char: "uint16_t"
        case .short: "int16_t"
        case .int: "int32_t"
        case .long: "int64_t"
        case .float: "float"
        case .double: "double"
        default: "void *"
        }
    }

    /// In a compiled method, which has the bits of a floating-point number.
    public var compiled: String {
        switch self {
        case .boolean, .byte, .char, .short, .int, .float: "int32_t"
        case .long, .double: "int64_t"
        default: "void *"
        }
    }

    /// A primitive type in Swift.
    public var swiftNumber: String {
        switch self {
        case .boolean: "Bool"
        case .byte: "Int8"
        case .char: "UInt16"
        case .short: "Int16"
        case .int: "Int32"
        case .long: "Int64"
        case .float: "Float"
        default: "Double"
        }
    }
}

/// Something of a Java class that Swift can call.
public struct ExportedMethod: Sendable {
    public enum Kind: Equatable, Sendable {
        case staticMethod, method, constructor
        case getter(isStatic: Bool), setter
        /// One of `SwiftMethods`, for the types that every library has.
        case support
    }

    public var kind: Kind
    /// The member as its class has it. Fields have their type as descriptor.
    public var ref: MethodRef
    /// The class that Swift has it in, which can inherit it.
    public var owner: String
    /// Without the object of the member.
    public var parameters: [(name: String, type: ExportedType)]
    /// Nil for void.
    public var returns: ExportedType?
    /// Whether the method of a superclass has the same types in Swift.
    public var overrides = false
    /// A parameter that has to be generic in Swift. A method of a superclass
    /// takes a more specific class there. In Java that is another overload, and
    /// Swift would take this one for an override.
    public var genericParameter: Int?
    /// The static method that the exported function calls.
    public var callee: MethodRef
    /// The name in the C header, which is unique there.
    public var cName = ""
    /// The types as Java writes them, with type parameters: those of
    /// `parameters`, and then the result.
    public var javaTypes: [String] = []
    /// The method/constructor generic signature's parameter types, when it has one.
    public var genericParameterTypes: [SignatureType]?
    /// The method/constructor generic signature's result type, when it has one.
    public var genericResultType: SignatureType?
    /// Generic type parameters declared by the method itself.
    public var genericTypeParameters: [String] = []
    /// For a field, the generic signature's field type.
    public var genericFieldType: SignatureType?

    /// Whether its first argument is the object that it belongs to.
    public var takesObject: Bool { kind == .method || kind == .getter(isStatic: false) || kind == .setter }
    public var isField: Bool { kind == .getter(isStatic: true) || kind == .getter(isStatic: false) || kind == .setter }

    /// As Java writes it, for comments and messages.
    public var signature: String {
        let types = javaTypes.count == parameters.count + 1
            ? javaTypes : parameters.map(\.type.java) + [returns?.java ?? "void"]
        let list = zip(types, parameters).map { "\($0) \($1.name)" }.joined(separator: ", ")
        switch kind {
        case .constructor: return "\(dotted(owner))(\(list))"
        case .getter: return "\(types.last!) \(dotted(owner)).\(ref.name)"
        case .setter: return "\(types[0]) \(dotted(owner)).\(ref.name)"
        default: return "\(types.last!) \(dotted(owner)).\(ref.name)(\(list))"
        }
    }
}

/// A Java class or interface that is a type in Swift.
public struct ExportedClass: Sendable {
    /// Its binary name.
    public var name: String
    public var isInterface: Bool
    public var isFinal: Bool
    /// Whether the members say that Swift can have objects of it. One that only
    /// has static members is an enum in Swift.
    public var isObject: Bool
    /// The closest superclass that is a type too.
    public var superclass: String?
    /// The interfaces that it implements and that are types, but not those that
    /// the superclass in Swift has.
    public var interfaces: [String]
    /// Its name in Swift, with those of the types around it.
    public var path: [String] = []
    /// For an interface: what a parameter of this type takes.
    public var protocolName = ""
    /// Generic type parameters declared by the class (input classes only).
    public var typeParameters: [String] = []
}

/// The single abstract method of a functional interface, as Swift sees it.
public struct ExportedSAM: Sendable {
    public var name: String
    public var descriptor: String
    public var parameters: [(name: String, type: ExportedType)]
    public var returns: ExportedType?
}

public struct ExportedSubclassConstructor: Sendable {
    public var descriptor: String
    public var factoryName: String
    public var supportName: String
}

public struct ExportedSubclass: Sendable {
    public var baseName: String
    public var adapterName: String
    public var handlerName: String
    public var methods: [ExportedSAM]
    public var constructors: [ExportedSubclassConstructor]
}

/// All that a library shows to Swift.
public struct ExportedAPI: Sendable {
    public init() {}
    /// A class comes after its superclass.
    public var classes: [ExportedClass] = []
    public var methods: [ExportedMethod] = []
    /// Functional interfaces by binary name.
    public var callbacks: [String: ExportedSAM] = [:]
    /// The abstract methods of interfaces that Swift can implement.
    public var interfaceMethods: [String: [ExportedSAM]] = [:]
    /// Interfaces whose proxy calls are emitted for Swift closures/delegates.
    public var callbackInterfaces: Set<String> = []
    /// Interface default methods and adapter methods that callbacks use.
    public var callbackRoots: [MethodRef] = []
    /// Concrete classes that Swift can implement by subclass delegate.
    public var subclasses: [ExportedSubclass] = []
    public var hasCallbacks: Bool { !callbackInterfaces.isEmpty }
    /// The classes with the methods that exported functions call, where that
    /// isn't a method of the library.
    public var bridges: [ClassFile] = []
    /// Whether Swift can have objects, and so needs what works for any object.
    public var hasObjects = false
    /// The interfaces of `String` and of the boxes, by their Swift types.
    public var valueInterfaces: [(swift: String, interfaces: [String])] = []
    /// Lines about what was left out.
    public var skipped: [String] = []

    public func find(_ name: String) -> ExportedClass? { classes.first { $0.name == name } }

    /// The names of the types with objects in the order of their numbers.
    public var typeNames: [String] { classes.filter(\.isObject).map(\.name).sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) } }
}

/// Finds what `--export` names. An option is a class, for all of its public
/// members, or a member of one, with its descriptor if not all of its overloads
/// are meant. `new` stands for the constructors. `find` gives a class of the
/// inputs or of the JDK.
///
/// The types of a whole class come with it, its public member classes too:
/// other classes of the inputs with all of their members, and collections of
/// the JDK. Of other classes of the JDK, Swift can have the objects, and their
/// members only if an option names them.
///
/// The runtime has some classes of the JDK in C, without all of their methods.
/// `isMissing` tells which of a class of the JDK can't be called.
public func exportedAPI(
    _ options: [String], module: String, isMissing: @escaping (MethodRef, Bool) throws -> Bool = { _, _ in false },
    find: @escaping (String) throws -> (file: ClassFile, isInput: Bool)?
) throws -> ExportedAPI {
    var finder = ExportFinder(find: find, isMissing: isMissing)
    for option in options { try finder.add(option) }
    var api = try finder.finish()
    nameExports(&api, module: module, isPlatform: isPlatformClassName) { name in
        let nesting = (try? finder.load(name))?.file.nesting
        return nesting?.kind == .member ? nesting?.enclosingClass : nil
    }
    return api
}

/// Classes of the JDK that a library is hard to use without.
private let commonJDKClasses: Set<String> = [
    "java/lang/Iterable", "java/util/Collection", "java/util/Iterator", "java/util/List", "java/util/Map",
    "java/util/Map$Entry", "java/util/Set",
]

/// These are the same for every object in Swift, or of no use there.
private let objectMethods: Set<String> = [
    "toString()", "equals(Ljava/lang/Object;)", "hashCode()", "getClass()", "notify()", "notifyAll()", "wait()", "wait(J)",
    "wait(JI)",
]

private struct Member {
    enum Kind { case method, constructor, field }
    var kind: Kind
    var isStatic: Bool
    var isFinal: Bool
    var name: String
    var descriptor: String
    var parameterNames: [String]
    /// The class that declares it, and whether that is a class of the JDK.
    var declarer: String
    var isPlatform: Bool
    /// Other classes in its header: checked exceptions, and arguments of types.
    var related: [String]
    var signature: String?

    var types: [ExportedType] {
        let types = kind == .field ? ([], descriptor) : descriptorTypes(descriptor)
        return (types.0 + [types.1]).compactMap(ExportedType.init(descriptor:))
    }
    var key: String { name + (kind == .field ? "" : String(descriptor.prefix { $0 != ")" }) + ")") }
}

private struct ExportFinder {
    let find: (String) throws -> (file: ClassFile, isInput: Bool)?
    let isMissing: (MethodRef, Bool) throws -> Bool
    private var files: [String: (file: ClassFile, isInput: Bool)?] = [:]
    /// The types, in the order in which they came up.
    private var order: [String] = []
    private var known = Set<String>()
    /// Those that something returns or takes.
    private var mentioned = Set<String>()
    /// Classes with all of their members, and which of them an option names.
    private var whole = Set<String>()
    private var named = Set<String>()
    private var queue: [String] = []
    /// Members that an option names, for classes that aren't whole.
    private var picked: [String: Set<String>] = [:]
    private var skipped: [String] = []

    init(
        find: @escaping (String) throws -> (file: ClassFile, isInput: Bool)?,
        isMissing: @escaping (MethodRef, Bool) throws -> Bool
    ) {
        self.find = find
        self.isMissing = isMissing
    }

    mutating func load(_ name: String) throws -> (file: ClassFile, isInput: Bool)? {
        if let known = files[name] { return known }
        let found = try find(name)
        files[name] = .some(found)
        return found
    }

    // MARK: Options

    mutating func add(_ option: String) throws {
        let descriptor = option.firstIndex(of: "(").map { String(option[$0...]) }
        let name = String(option.prefix { $0 != "(" }).replacingOccurrences(of: ".", with: "/")
        if descriptor == nil, let binary = try classNamed(name) {
            guard try hasMembers(binary) else {
                throw BuildError.io("--export \(option): nothing there can be exported")
            }
            note(binary)
            named.insert(binary)
            include(binary)
            return
        }
        guard let slash = name.lastIndex(of: "/"), let binary = try classNamed(String(name[..<slash])) else {
            throw BuildError.io("--export \(option): the inputs and the JDK have no such class or method")
        }
        let wanted = String(name[name.index(after: slash)...])
        let file = try load(binary)!.file
        let found = try members(of: binary).filter {
            $0.kind == .constructor ? wanted == "new" : $0.name == wanted
        }.filter { descriptor == nil || $0.descriptor == descriptor }
        if found.isEmpty {
            let others = file.methods.filter { ($0.name == "<init>" ? "new" : $0.name) == wanted }
            let reasons = others.map { method in
                let types = descriptorTypes(method.descriptor).parameters.map(javaTypeName).joined(separator: ", ")
                return "\n    \(dotted(binary)).\(wanted)(\(types)) is not "
                    + (method.accessFlags & 0x0001 == 0 ? "public" : "one that Swift can call")
            }
            throw BuildError.io("--export \(option): nothing there can be exported" + reasons.joined())
        }
        note(binary)
        for member in found {
            guard try problem(of: member, in: binary) == nil else {
                if found.count == 1 { throw BuildError.io("--export \(option): \(try problem(of: member, in: binary)!)") }
                continue
            }
            picked[binary, default: []].insert(member.key)
            for type in member.types { try mention(type, follows: false) }
        }
    }

    /// The class with this name. Member classes have a `$` in it, for which a
    /// dot does too.
    private mutating func classNamed(_ name: String) throws -> String? {
        var name = name
        while true {
            if try load(name) != nil { return name }
            guard let slash = name.lastIndex(of: "/") else { return nil }
            name.replaceSubrange(slash ... slash, with: "$")
        }
    }

    private mutating func hasMembers(_ name: String) throws -> Bool {
        try members(of: name).contains { !isInherited($0, in: name) }
    }

    private func isInherited(_ member: Member, in name: String) -> Bool { member.isPlatform && member.declarer != name }

    // MARK: What belongs to it

    private mutating func note(_ name: String) {
        if known.insert(name).inserted { order.append(name) }
    }

    private mutating func include(_ name: String) {
        if whole.insert(name).inserted { queue.append(name) }
    }

    /// The class of the type is one in Swift too. `follows` says that classes
    /// of the inputs bring their members.
    private mutating func mention(_ type: ExportedType, follows: Bool) throws {
        guard let name = type.className, let found = try load(name) else { return }
        note(name)
        mentioned.insert(name)
        if follows && found.isInput || commonJDKClasses.contains(name) { include(name) }
    }

    private mutating func problem(of member: Member, in name: String) throws -> String? {
        for type in member.types {
            guard let missing = type.className, try load(missing) == nil else { continue }
            return "\(title(member, in: name)): there is no class \(dotted(missing))"
        }
        return nil
    }

    private func title(_ member: Member, in name: String) -> String {
        switch member.kind {
        case .field: return "\(dotted(name)).\(member.name)"
        case .method, .constructor:
            let list = descriptorTypes(member.descriptor).parameters.map(javaTypeName).joined(separator: ", ")
            return "\(dotted(name)).\(member.kind == .constructor ? "new" : member.name)(\(list))"
        }
    }

    mutating func finish() throws -> ExportedAPI {
        // What the classes of the inputs have, and classes of options.
        while let name = queue.popLast() {
            if let found = try load(name), found.isInput {
                for inner in found.file.memberClasses where try load(inner)?.file.nesting.map({ $0.accessFlags & 0x0001 != 0 }) == true {
                    note(inner)
                    include(inner)
                }
            }
            for member in try members(of: name) where !isInherited(member, in: name) || named.contains(name) {
                let isListed = !(commonJDKClasses.contains(name) && !named.contains(name))
                guard isListed, try problem(of: member, in: name) == nil else { continue }
                for type in member.types { try mention(type, follows: true) }
                for related in member.related where try load(related)?.isInput == true {
                    try mention(.object(related), follows: true)
                }
            }
        }
        // What JDK classes have by themselves comes along where it needs no
        // other types than those that are there. That can add collections.
        var chosen: [String: [Member]] = [:]
        var before = -1
        while before != known.count {
            before = known.count
            // Collections in Swift need these two.
            for name in order {
                let interfaces = try allInterfaces(of: name)
                for needed in ["java/lang/Iterable", "java/util/Map"] where interfaces.contains(needed) || name == needed {
                    try mention(.object(needed), follows: false)
                }
            }
            chosen = [:]
            for name in order {
                chosen[name] = try members(of: name).filter { member in
                    if picked[name]?.contains(member.key) == true { return true }
                    guard whole.contains(name), try problem(of: member, in: name) == nil else { return false }
                    let isExtra = isInherited(member, in: name) || commonJDKClasses.contains(name)
                    guard isExtra, !named.contains(name) else { return true }
                    // Swift has literals in place of `List.of`.
                    if commonJDKClasses.contains(name) && member.isStatic { return false }
                    let types = member.types.compactMap(\.className)
                    return types.allSatisfy { known.contains($0) || commonJDKClasses.contains($0) }
                }
                for member in chosen[name]! { for type in member.types { try mention(type, follows: false) } }
            }
        }
        for name in order where whole.contains(name) {
            for member in try members(of: name) {
                if let problem = try problem(of: member, in: name) { skipped.append(problem) }
            }
        }
        // The types around a member class are there for its name.
        for name in order {
            var inner = name
            while let nesting = try load(inner)?.file.nesting, nesting.kind == .member, let outer = nesting.enclosingClass,
                try load(outer) != nil
            {
                note(outer)
                inner = outer
            }
        }
        return try build(chosen)
    }

    // MARK: Members

    /// The public members of a class, its own and those that it inherits,
    /// without the ones that all objects have.
    private mutating func members(of name: String) throws -> [Member] {
        guard let file = try load(name)?.file else { return [] }
        var result: [Member] = []
        var seen = Set<String>()
        // What Java's compiler added for a method with type parameters:
        // `compareTo(Object)`, where the class has `compareTo(Shape)`.
        var bridged = Set<String>()
        func add(_ file: ClassFile, inherits: Bool) throws {
            let isPlatform = isPlatformClassName(file.thisClass)
            for method in file.methods {
                let isConstructor = method.name == "<init>"
                let isStatic = method.accessFlags & 0x0008 != 0
                // Public, and not one that the compiler of Java made.
                guard method.accessFlags & 0x0001 != 0, method.accessFlags & 0x1000 == 0, method.name != "<clinit>",
                    !isConstructor || !inherits && file.accessFlags & 0x0600 == 0,
                    !(inherits && isStatic && (isPlatform || file.accessFlags & 0x0200 != 0))
                else { continue }
                let types = descriptorTypes(method.descriptor)
                let signature = file.signature(in: method.attributes)
                let member = Member(
                    kind: isConstructor ? .constructor : .method, isStatic: isStatic,
                    isFinal: method.accessFlags & 0x0010 != 0, name: method.name, descriptor: method.descriptor,
                    parameterNames: parameterNames(of: method, count: types.parameters.count, types: types.parameters, in: file),
                    declarer: file.thisClass, isPlatform: isPlatform, related: exceptions(of: method, in: file) + (signature.map(classesInSignature) ?? []), signature: signature)
                // It also adds them where the class of the method isn't public.
                guard isConstructor || !objectMethods.contains(member.key),
                    !bridged.contains(member.key) || file.accessFlags & 0x0001 == 0,
                    seen.insert(member.key).inserted
                else { continue }
                if isPlatform, !inherits,
                    try isMissing(
                        MethodRef(className: file.thisClass, name: method.name, descriptor: method.descriptor), isStatic)
                { continue }
                result.append(member)
            }
            for method in file.methods where method.accessFlags & 0x1040 == 0x1040 {
                bridged.insert(method.name + method.descriptor.prefix { $0 != ")" } + ")")
            }
            for field in file.fields where field.accessFlags & 0x1001 == 0x0001 {
                let signature = file.signature(in: field.attributes)
                let member = Member(
                    kind: .field, isStatic: field.accessFlags & 0x0008 != 0, isFinal: field.accessFlags & 0x0010 != 0,
                    name: field.name, descriptor: field.descriptor, parameterNames: [], declarer: file.thisClass,
                    isPlatform: isPlatform, related: signature.map(classesInSignature) ?? [], signature: signature)
                if seen.insert(member.key).inserted { result.append(member) }
            }
        }
        try add(file, inherits: false)
        var superclass = file.accessFlags & 0x0200 != 0 ? nil : file.superClass
        while let next = superclass, next != "java/lang/Object", let found = try load(next)?.file {
            try add(found, inherits: true)
            superclass = found.superClass
        }
        for interface in try allInterfaces(of: name).filter({ $0 != name }) {
            if let found = try load(interface)?.file { try add(found, inherits: true) }
        }
        return result
    }

    /// All that it implements or extends, subinterfaces first.
    private mutating func allInterfaces(of name: String) throws -> [String] {
        var result: [String] = []
        var classes: [String] = []
        var next: String? = name
        while let current = next, let file = try load(current)?.file {
            classes.append(current)
            next = file.accessFlags & 0x0200 != 0 ? nil : file.superClass
        }
        func visit(_ interface: String, _ files: inout [String: [String]]) throws {
            guard files[interface] == nil else { return }
            let parents = try load(interface)?.file.interfaces ?? []
            files[interface] = parents
            for parent in parents { try visit(parent, &files) }
        }
        var parents: [String: [String]] = [:]
        for name in classes { for interface in try load(name)!.file.interfaces { try visit(interface, &parents) } }
        // One comes after all that extend it.
        var pending = parents.keys.sorted()
        while !pending.isEmpty {
            let ready = pending.filter { candidate in !pending.contains { parents[$0]!.contains(candidate) } }
            guard !ready.isEmpty else { break }
            result += ready
            pending.removeAll(where: ready.contains)
        }
        return result
    }

    private func exceptions(of method: MethodInfo, in file: ClassFile) -> [String] {
        guard let attribute = method.attributes.first(where: { $0.name == "Exceptions" }) else { return [] }
        let bytes = [UInt8](attribute.data)
        return stride(from: 2, to: bytes.count - 1, by: 2).compactMap {
            try? file.pool.className(at: Int(bytes[$0]) << 8 | Int(bytes[$0 + 1]), source: file.thisClass)
        }
    }

    // MARK: Callbacks

    /// The abstract methods of an interface, ignoring Object methods and
    /// default methods.
    private mutating func abstractMethods(of name: String) throws -> [ExportedSAM] {
        var abstracts: [(name: String, descriptor: String, declaring: String)] = []
        var seen = Set<String>()
        func visit(_ interface: String) throws {
            guard let file = try load(interface)?.file, file.accessFlags & 0x0200 != 0 else { return }
            for method in file.methods where method.accessFlags & 0x0008 == 0
                && method.accessFlags & 0x0400 != 0 && method.accessFlags & 0x1040 == 0
                && method.name != "<init>" && method.name != "<clinit>"
                && !objectMethods.contains(method.name + method.descriptor)
            {
                let key = method.name + method.descriptor
                if seen.insert(key).inserted {
                    abstracts.append((method.name, method.descriptor, interface))
                }
            }
            for parent in file.interfaces where seen.insert("iface:" + parent).inserted {
                try visit(parent)
            }
        }
        try visit(name)
        var result: [ExportedSAM] = []
        for (methodName, descriptor, _) in abstracts {
            let parsed = descriptorTypes(descriptor)
            let types = parsed.parameters.map { ExportedType(descriptor: $0) }
            let returns = ExportedType(descriptor: parsed.returns)
            guard !types.contains(where: { $0 == nil }), returns != nil || parsed.returns == "V" else { continue }
            result.append(ExportedSAM(
                name: methodName, descriptor: descriptor,
                parameters: types.enumerated().map { ("arg\($0.offset)", $0.element!) },
                returns: returns))
        }
        return result
    }

    /// Concrete (default) methods of an interface, including inherited ones.
    private mutating func defaultMethods(of name: String) throws -> [ExportedSAM] {
        var methods: [(name: String, descriptor: String)] = []
        var seen = Set<String>()
        func visit(_ interface: String) throws {
            guard let file = try load(interface)?.file, file.accessFlags & 0x0200 != 0 else { return }
            for method in file.methods where method.accessFlags & 0x0008 == 0
                && method.accessFlags & 0x0002 == 0 && method.accessFlags & 0x0400 == 0
                && method.accessFlags & 0x1040 == 0 && method.code != nil
                && method.name != "<init>" && method.name != "<clinit>"
                && !objectMethods.contains(method.name + method.descriptor)
            {
                let key = method.name + method.descriptor
                if seen.insert(key).inserted { methods.append((method.name, method.descriptor)) }
            }
            for parent in file.interfaces where seen.insert("iface:" + parent).inserted {
                try visit(parent)
            }
        }
        try visit(name)
        var result: [ExportedSAM] = []
        for (methodName, descriptor) in methods {
            let parsed = descriptorTypes(descriptor)
            let types = parsed.parameters.map { ExportedType(descriptor: $0) }
            let returns = ExportedType(descriptor: parsed.returns)
            guard !types.contains(where: { $0 == nil }), returns != nil || parsed.returns == "V" else { continue }
            result.append(ExportedSAM(
                name: methodName, descriptor: descriptor,
                parameters: types.enumerated().map { ("arg\($0.offset)", $0.element!) },
                returns: returns))
        }
        return result
    }

    // MARK: The result

    private mutating func build(_ chosen: [String: [Member]]) throws -> ExportedAPI {
        var api = ExportedAPI()
        // Superclasses first.
        var superclasses: [String: String] = [:]
        for name in order {
            guard let file = try load(name)?.file, file.accessFlags & 0x0200 == 0 else { continue }
            var next = file.superClass
            while let current = next, !known.contains(current) { next = try load(current)?.file.superClass }
            superclasses[name] = next
        }
        func depth(_ name: String) -> Int { superclasses[name].map { depth($0) + 1 } ?? 0 }
        let sorted = order.enumerated().sorted { (depth($0.element), $0.offset) < (depth($1.element), $1.offset) }.map(\.element)

        var isObject: [String: Bool] = [:]
        for name in sorted {
            let members = chosen[name] ?? []
            let hasInstanceMembers = members.contains { $0.kind != .constructor && !$0.isStatic }
            let isUtility = !hasInstanceMembers && members.contains { $0.kind != .constructor }
            let constructors = members.filter { $0.kind == .constructor }
            // Java gives a class without constructors one.
            let isOnlyDefault = constructors.count == 1 && constructors[0].descriptor == "()V"
                && picked[name]?.contains(constructors[0].key) != true
            isObject[name] = mentioned.contains(name) || hasInstanceMembers
                || !constructors.isEmpty && !(isUtility && isOnlyDefault)
        }
        // A superclass of a type with objects has objects.
        for name in sorted.reversed() where isObject[name] == true { if let parent = superclasses[name] { isObject[parent] = true } }
        let objects = isObject
        api.hasObjects = objects.values.contains(true)

        for name in sorted {
            let file = try load(name)!.file
            let isInterface = file.accessFlags & 0x0200 != 0
            let interfaces = try allInterfaces(of: name).filter { known.contains($0) }
            let inherited = Set(try superclasses[name].map { try allInterfaces(of: $0) } ?? [])
            var typeParameters: [String] = []
            if !isPlatformClassName(name), let text = file.signature(in: file.attributes),
                let parsed = GenericSignature(text)
            {
                typeParameters = parsed.parameters.map(\.name)
            }
            api.classes.append(ExportedClass(
                name: name, isInterface: isInterface, isFinal: file.accessFlags & 0x0010 != 0,
                isObject: objects[name]!, superclass: superclasses[name],
                interfaces: interfaces.filter { !inherited.contains($0) },
                typeParameters: typeParameters))
        }
        if api.hasObjects {
            for (name, swift) in [("java/lang/String", "String")] + ExportedType.boxes.map({ ($0.key, $0.value.swiftNumber) }).sorted(by: { $0.0 < $1.0 }) {
                let interfaces = try allInterfaces(of: name).filter { known.contains($0) }
                if !interfaces.isEmpty { api.valueInterfaces.append((swift, interfaces)) }
            }
        }
        try addMethods(chosen, to: &api)
        for name in sorted where api.find(name)?.isInterface == true {
            let abstracts = try abstractMethods(of: name)
            let defaults = try defaultMethods(of: name)
            var all: [ExportedSAM] = []
            var seenKeys = Set<String>()
            for method in abstracts + defaults where seenKeys.insert(method.name + method.descriptor).inserted {
                all.append(method)
            }
            if !all.isEmpty { api.interfaceMethods[name] = all }
            if abstracts.count == 1 { api.callbacks[name] = abstracts[0] }
        }
        func usesInterface(_ type: ExportedType) -> Bool {
            switch type {
            case .object(let name): return api.find(name)?.isInterface == true && api.interfaceMethods[name] != nil
            case .array(let element): return usesInterface(element)
            default: return false
            }
        }
        for method in api.methods where method.kind != .support && method.kind != .setter {
            for parameter in method.parameters where usesInterface(parameter.type) {
                if case .object(let name) = parameter.type {
                    api.callbackInterfaces.insert(name)
                    // Also cover interfaces that it extends.
                    var pending = [name]
                    while let current = pending.popLast() {
                        guard let file = try load(current)?.file else { continue }
                        for parent in file.interfaces where api.callbackInterfaces.insert(parent).inserted {
                            pending.append(parent)
                        }
                    }
                }
            }
        }
        // Default methods of callback interfaces need their bodies compiled
        // for the proxy class vtable to call them directly.
        var defaultRoots: [MethodRef] = []
        var visited = Set<String>()
        for root in api.callbackInterfaces.sorted() {
            var pending = [root]
            while let current = pending.popLast(), visited.insert(current).inserted {
                guard let file = try load(current)?.file else { continue }
                for method in file.methods where method.accessFlags & 0x000A == 0
                    && method.code != nil && method.name != "<init>" && method.name != "<clinit>"
                {
                    defaultRoots.append(MethodRef(
                        className: current, name: method.name, descriptor: method.descriptor))
                }
                pending += file.interfaces
            }
        }
        // Concrete classes implemented by a generated Java subclass and a
        // Swift delegate. Abstract and final classes are left for later.
        for name in sorted {
            guard let file = try load(name)?.file, !isPlatformClassName(name),
                file.accessFlags & 0x0001 != 0, file.accessFlags & 0x0200 == 0,
                file.accessFlags & 0x0400 == 0, file.accessFlags & 0x0010 == 0
            else { continue }
            var methods: [ExportedSAM] = []
            var seenMethods = Set<String>()
            var currentClass: String? = name
            while let className = currentClass, let classFile = try load(className)?.file {
                if className != name, isPlatformClassName(className) { break }
                for method in classFile.methods where method.name != "<init>" && method.name != "<clinit>" {
                    let key = method.name + method.descriptor
                    guard seenMethods.insert(key).inserted else { continue }
                    guard method.accessFlags & 0x0008 == 0, method.accessFlags & 0x0002 == 0,
                        method.accessFlags & 0x1040 == 0,
                        (method.accessFlags & 0x0001 != 0 || method.accessFlags & 0x0004 != 0)
                    else { continue }
                    if method.accessFlags & 0x0010 != 0 { continue }
                    let parsed = descriptorTypes(method.descriptor)
                    let types = parsed.parameters.map { ExportedType(descriptor: $0) }
                    let returns = ExportedType(descriptor: parsed.returns)
                    guard !types.contains(where: { $0 == nil }),
                        returns != nil || parsed.returns == "V" else { continue }
                    methods.append(ExportedSAM(
                        name: method.name, descriptor: method.descriptor,
                        parameters: types.enumerated().map { ("arg\($0.offset)", $0.element!) },
                        returns: returns))
                }
                guard let superName = classFile.superClass, !isPlatformClassName(superName) else { break }
                currentClass = superName
            }
            guard !methods.isEmpty else { continue }
            let publicConstructors = file.methods.filter { method in
                method.name == "<init>" && method.accessFlags & 0x0001 != 0
                    && api.methods.contains(where: { candidate in
                        candidate.kind == .constructor && candidate.owner == name
                            && candidate.ref.descriptor == method.descriptor
                    })
            }
            guard !publicConstructors.isEmpty else { continue }
            let baseIdent = identifier(name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "$", with: "_"))
            let handlerName = "\(BridgeClass.prefix)\(name)$Handler"
            let adapterName = "\(BridgeClass.prefix)\(name)$Adapter"
            var adapterConstructors: [SubclassAdapterConstructor] = []
            var constructors: [ExportedSubclassConstructor] = []
            for (index, ctor) in publicConstructors.enumerated() {
                let factoryName = "$sbNew\(index)"
                adapterConstructors.append(SubclassAdapterConstructor(
                    descriptor: ctor.descriptor, factoryName: factoryName))
                constructors.append(ExportedSubclassConstructor(
                    descriptor: ctor.descriptor, factoryName: factoryName,
                    supportName: "subclass_\(baseIdent)_\(index)"))
            }
            let adapterMethods = methods.map { method -> SubclassAdapterMethod in
                let flags = file.methods.first { $0.name == method.name && $0.descriptor == method.descriptor }?.accessFlags ?? 0x0001
                return SubclassAdapterMethod(name: method.name, descriptor: method.descriptor, accessFlags: flags)
            }
            do {
                let made = try SubclassAdapter.make(
                    baseName: name, handlerName: handlerName, adapterName: adapterName,
                    methods: adapterMethods, constructors: adapterConstructors)
                api.bridges.append(made.adapter)
                api.bridges.append(made.handler)
                api.callbackInterfaces.insert(handlerName)
                for method in methods {
                    defaultRoots.append(MethodRef(className: adapterName, name: method.name, descriptor: method.descriptor))
                }
                for ctor in constructors {
                    let factoryDescriptor = made.factories.first { $0.name == ctor.factoryName }!.descriptor
                    let ref = MethodRef(className: adapterName, name: ctor.factoryName, descriptor: factoryDescriptor)
                    let params = descriptorTypes(factoryDescriptor).parameters.compactMap(ExportedType.init)
                    api.methods.append(ExportedMethod(
                        kind: .support, ref: MethodRef(
                            className: "java/util/SwiftMethods", name: ctor.supportName, descriptor: factoryDescriptor),
                        owner: "java/util/SwiftMethods",
                        parameters: params.enumerated().map { index, type in ("arg\(index)", type) },
                        returns: .object(name), callee: ref))
                    defaultRoots.append(ref)
                }
                api.subclasses.append(ExportedSubclass(
                    baseName: name, adapterName: adapterName, handlerName: handlerName,
                    methods: methods, constructors: constructors))
            } catch {
                // A shape this increment cannot subclass is skipped, not fatal.
            }
        }
        api.callbackRoots = defaultRoots
        api.skipped = skipped
        return api
    }

    private mutating func addMethods(_ chosen: [String: [Member]], to api: inout ExportedAPI) throws {
        /// By class, what Swift finds in it and in its superclasses.
        var available: [String: [String: ExportedMethod]] = [:]
        func isSubclass(_ name: String, of other: String) -> Bool {
            var next: String? = name
            while let current = next {
                if current == other { return true }
                next = api.find(current)?.superclass
            }
            return false
        }
        /// Whether Swift converts the first type to the second one where it
        /// compares a method with that of a superclass.
        func converts(_ from: ExportedType, to: ExportedType) -> Bool {
            switch (from, to) {
            case (.object(let from), .object(let to)): isSubclass(from, of: to) && api.find(to)?.isInterface == false
            case (_, .box(from)): true
            default: from == to
            }
        }
        func hides(_ method: ExportedMethod, _ other: ExportedMethod) -> Bool {
            method.kind == other.kind && method.ref.name == other.ref.name && !method.isField
                && method.parameters.count == other.parameters.count
                && zip(other.parameters, method.parameters).allSatisfy { converts($0.type, to: $1.type) }
        }
        for type in api.classes {
            var inherited = type.superclass.flatMap { available[$0] } ?? [:]
            var own: [String: ExportedMethod] = [:]
            var bridges: [BridgeMethod] = []
            let bridgeName = BridgeClass.prefix + type.name
            func bridge(_ action: BridgeMethod.Action, _ member: Member, _ name: String) -> MethodRef {
                let method = BridgeMethod(
                    name: "\(name)$\(bridges.count)", action: action, owner: type.name, member: member.name,
                    memberDescriptor: member.descriptor)
                bridges.append(method)
                return MethodRef(className: bridgeName, name: method.name, descriptor: method.descriptor)
            }
            // A method goes before a field with its name.
            let members = (chosen[type.name] ?? []).filter { $0.kind != .field } + (chosen[type.name] ?? []).filter { $0.kind == .field }
            for member in members {
                if member.kind == .constructor && !type.isObject { continue }
                let types = member.kind == .field ? ([], member.descriptor) : descriptorTypes(member.descriptor)
                var method = ExportedMethod(
                    kind: .staticMethod,
                    ref: MethodRef(className: member.declarer, name: member.name, descriptor: member.descriptor),
                    owner: type.name,
                    parameters: zip(member.parameterNames, types.0).map { ($0, ExportedType(descriptor: $1)!) },
                    returns: ExportedType(descriptor: types.1),
                    callee: MethodRef(className: member.declarer, name: member.name, descriptor: member.descriptor))
                if let signature = member.signature { method.javaTypes = javaTypes(inSignature: signature) }
                if let signature = member.signature, let parsed = GenericSignature(signature) {
                    if member.kind == .field {
                        method.genericFieldType = parsed.types.first
                    } else {
                        func variableCounts(_ type: SignatureType, _ counts: inout [String: Int]) {
                            switch type {
                            case .variable(let name): counts[name, default: 0] += 1
                            case .named(_, let args, let owner):
                                for arg in args { variableCounts(arg, &counts) }
                                if let owner { variableCounts(owner, &counts) }
                            case .array(let element): variableCounts(element, &counts)
                            case .extends(let bound), .supertype(let bound): variableCounts(bound, &counts)
                            default: break
                            }
                        }
                        var counts: [String: Int] = [:]
                        for type in parsed.types { variableCounts(type, &counts) }
                        // A variable shared by two parameters cannot enforce
                        // the same Swift type without rejecting JVM-accepted
                        // raw calls; keep the erased Swift signature for those.
                        let repeats = counts.values.contains { $0 > 1 }
                        if parsed.types.count == method.parameters.count, !repeats {
                            var names = parsed.parameters.map(\.name)
                            var collisionNames = Set(type.typeParameters)
                            var rename: [String: SignatureType] = [:]
                            for index in names.indices where collisionNames.contains(names[index]) {
                                var candidate = names[index] + "_"
                                while collisionNames.contains(candidate) { candidate += "_" }
                                collisionNames.insert(candidate)
                                rename[names[index]] = .variable(candidate)
                                names[index] = candidate
                            }
                            method.genericParameterTypes = parsed.types.map { $0.substituting(rename) }
                            method.genericTypeParameters = names
                            let result = parsed.result?.substituting(rename)
                            if case .primitive("V")? = result {
                                method.genericResultType = nil
                            } else {
                                method.genericResultType = result
                            }
                        }
                    }
                }
                switch member.kind {
                case .constructor: method.kind = .constructor; method.returns = .object(type.name)
                case .field: method.kind = .getter(isStatic: member.isStatic)
                case .method where !member.isStatic: method.kind = .method
                case .method: break
                }
                let name = method.kind == .constructor ? "init" : swiftIdentifier(member.name)
                let place = method.isField ? name : "\(name)(\(method.parameters.map(\.type.descriptor).joined()))"
                let key = (member.isStatic ? "static " : "") + place
                if method.isField, own[(member.isStatic ? "static " : "") + name + "()"] != nil
                    || inherited[(member.isStatic ? "static " : "") + name + "()"] != nil || reservedMemberNames.contains(name)
                {
                    let line = "\(title(member, in: member.declarer)): Swift has something else with this name"
                    if !skipped.contains(line) { skipped.append(line) }
                    continue
                }
                if own[key] != nil {
                    skipped.append("\(title(member, in: type.name)): Swift has something else with this name")
                    continue
                }
                if let known = inherited[key], method.kind != .constructor {
                    // The one that is there calls the method of the object's
                    // class. It has to be a new one only if this one returns
                    // something more specific, or is static.
                    guard !method.isField, known.returns != method.returns || member.isStatic,
                        known.ref != method.ref
                    else { continue }
                    if known.returns != method.returns {
                        guard case .object(let old)? = known.returns, case .object(let new)? = method.returns,
                            old == "java/lang/Object" || isSubclass(new, of: old) && api.find(old)?.isInterface == false
                        else { continue }
                    }
                    method.overrides = true
                } else if method.kind == .constructor {
                    method.overrides = type.superclass != nil && inherited[key] != nil
                }
                if !method.overrides, let hidden = inherited.values.first(where: { hides(method, $0) }) {
                    method.genericParameter = zip(method.parameters, hidden.parameters).enumerated().first { _, types in
                        if case .object = types.0.type { types.0.type != types.1.type } else { false }
                    }?.offset
                    if method.genericParameter == nil {
                        skipped.append("\(title(member, in: type.name)): Swift takes it for one of a superclass")
                        continue
                    }
                }
                switch member.kind {
                case .constructor: method.callee = bridge(.make, member, "new")
                case .field where member.isStatic && member.isPlatform:
                    // The runtime can have the class without this field.
                    let file = try load(member.declarer)!.file
                    let field = file.fields.first { $0.name == member.name }!
                    let isConstant = field.attributes.contains { $0.name == "ConstantValue" }
                    method.callee = bridge(
                        isConstant ? .constant(field, file) : .read(isStatic: true), member, "get$" + member.name)
                case .field: method.callee = bridge(.read(isStatic: member.isStatic), member, "get$" + member.name)
                case .method where !member.isStatic:
                    method.callee = bridge(.call(isInterface: type.isInterface), member, member.name)
                // The runtime has some classes of the JDK in C. Only a call in
                // bytecode finds the function.
                case .method where member.isPlatform:
                    method.callee = bridge(.callStatic(isInterface: type.isInterface), member, member.name)
                case .method: break
                }
                own[key] = method
                api.methods.append(method)
                if member.kind == .field, !member.isStatic, !member.isFinal {
                    var setter = method
                    setter.kind = .setter
                    setter.parameters = [("newValue", method.returns!)]
                    setter.returns = nil
                    setter.javaTypes = []
                    setter.genericFieldType = method.genericFieldType
                    setter.callee = bridge(.write, member, "set$" + member.name)
                    api.methods.append(setter)
                }
            }
            if !bridges.isEmpty { api.bridges.append(try BridgeClass.make(name: bridgeName, methods: bridges)) }
            // Constructors aren't inherited further than this.
            inherited = inherited.filter { !$0.key.hasPrefix("init(") }
            available[type.name] = inherited.merging(own) { $1 }
        }
        guard api.hasObjects else { return }
        func support(_ name: String, _ parameters: [ExportedType], _ returns: ExportedType) {
            let ref = MethodRef(
                className: "java/util/SwiftMethods", name: name,
                descriptor: "(\(parameters.map(\.descriptor).joined()))\(returns.descriptor)")
            api.methods.append(ExportedMethod(
                kind: .support, ref: ref, owner: ref.className,
                parameters: parameters.enumerated().map { ("arg\($0)", $1) }, returns: returns, callee: ref))
        }
        support("text", [.anyObject], .string)
        support("equal", [.anyObject, .anyObject], .boolean)
        support("hash", [.anyObject], .int)
        if known.contains("java/lang/Iterable") {
            support("elements", [.object("java/lang/Iterable")], .array(.anyObject))
            support("list", [.array(.anyObject)], .object("java/util/List"))
            if known.contains("java/util/Set") { support("set", [.array(.anyObject)], .object("java/util/Set")) }
        }
        if known.contains("java/util/Map") {
            support("entries", [.object("java/util/Map")], .array(.anyObject))
            support("map", [.array(.anyObject)], .object("java/util/Map"))
        }
    }
}

/// Members that all objects have in Swift.
private let reservedMemberNames: Set<String> = [
    "as", "className", "description", "equals", "fromJava", "hash", "hashCode", "hashValue", "isSame", "toJava", "toString",
]

// MARK: - Descriptors

/// The descriptors of the parameters and of the result.
func descriptorTypes(_ descriptor: String) -> (parameters: [String], returns: String) {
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

public func javaTypeName(_ descriptor: String) -> String { ExportedType(descriptor: descriptor)?.java ?? "void" }

/// From the class file, which has them after `javac -parameters` or `-g`.
private func parameterNames(
    of method: MethodInfo, count: Int, types: [String], in classFile: ClassFile
) -> [String] {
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
        var slot = method.accessFlags & 0x0008 != 0 ? 0 : 1
        for (index, type) in types.enumerated() {
            if let name = named[slot] { names[index] = name }
            slot += type == "J" || type == "D" ? 2 : 1
        }
    }
    names = names.map(swiftIdentifier)
    return Set(names).count == names.count ? names : (0 ..< count).map { "arg\($0)" }
}
