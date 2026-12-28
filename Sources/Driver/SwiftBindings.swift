import Foundation

// The Swift source of a library: a class for each Java class or interface that
// Swift sees, and what all of them need.

/// The types and functions that `api` has in Swift, for the module `name`.
func swiftSource(_ api: ExportedAPI, name: String) -> String {
    var writer = SwiftWriter(api: api, module: "C" + name)
    return writer.source()
}

private struct SwiftWriter {
    let api: ExportedAPI
    let module: String
    let classes: [String: ExportedClass]
    let numbers: [String: Int]
    let methods: [String: [ExportedMethod]]
    /// The types that are members of each one.
    var children: [String: [String: String]] = [:]
    /// Those that something hides where they are used, and that need another name.
    var aliases = Set<String>()

    init(api: ExportedAPI, module: String) {
        self.api = api
        self.module = module
        classes = Dictionary(uniqueKeysWithValues: api.classes.map { ($0.name, $0) })
        numbers = Dictionary(uniqueKeysWithValues: api.typeNames.enumerated().map { ($1, $0) })
        methods = Dictionary(grouping: api.methods, by: \.owner)
        for type in api.classes where type.path.count > 1 {
            children[type.path.dropLast().joined(separator: "."), default: [:]][type.path.last!] = type.name
        }
    }

    mutating func source() -> String {
        var lines = ["// \(SwiftPackageLayout.mark)", "import \(module)", "import Foundation"]
        for type in api.classes {
            lines.append("")
            let declaration = self.declaration(type)
            guard type.path.count > 1 else {
                lines += declaration
                continue
            }
            lines.append("extension \(type.path.dropLast().map(swiftName).joined(separator: ".")) {")
            lines += declaration.map(indented)
            lines.append("}")
        }
        for type in api.classes where type.isInterface {
            let parents = type.interfaces.compactMap { classes[$0]?.protocolName }
            lines += [
                "", "/// What a Java parameter of the type \(dotted(type.name)) takes.",
                "public protocol \(type.protocolName): \((parents.isEmpty ? ["JavaValue"] : parents).joined(separator: ", ")) {}",
            ]
        }
        for name in aliases.sorted() {
            lines += ["", "public typealias \(identifier(name)) = \(classes[name]!.path.map(swiftName).joined(separator: "."))"]
        }
        lines.append("")
        if api.hasObjects { lines += objectSupport() }
        lines += support().components(separatedBy: "\n")
        return lines.joined(separator: "\n")
    }

    // MARK: Types

    /// The name of a type where `scope` uses it.
    private mutating func reference(_ name: String, from scope: ExportedClass?) -> String {
        guard let type = classes[name] else { return "JavaObject" }
        var around = scope
        while let current = around {
            // Swift looks in the type, its superclasses and the types around it.
            var parent: ExportedClass? = current
            while let known = parent {
                if let hiding = children[known.path.joined(separator: ".")]?[type.path[0]], classes[hiding]?.path != [type.path[0]] {
                    aliases.insert(name)
                    return identifier(name)
                }
                parent = known.superclass.flatMap { classes[$0] }
            }
            let outer = Array(current.path.dropLast())
            around = outer.isEmpty ? nil : api.classes.first { $0.path == outer }
        }
        return type.path.map(swiftName).joined(separator: ".")
    }

    /// Without the mark for null.
    private mutating func parameterType(_ type: ExportedType, from scope: ExportedClass) -> String {
        switch type {
        case .string: return "String"
        case .numbers(.byte): return "Data"
        case .numbers(let element): return "[\(element.swiftNumber)]"
        case .box(let primitive): return primitive.swiftNumber
        case .array(let element): return "[\(parameterType(element, from: scope))?]"
        case .object("java/lang/Object"): return "(any JavaValue)"
        case .object(let name):
            if let type = classes[name], type.isInterface { return "(any \(type.protocolName))" }
            return reference(name, from: scope)
        default: return type.swiftNumber
        }
    }

    private mutating func resultType(_ type: ExportedType, from scope: ExportedClass) -> String {
        switch type {
        case .array(let element): "[\(resultType(element, from: scope))?]"
        case .object(let name): reference(name, from: scope)
        default: parameterType(type, from: scope)
        }
    }

    /// A Java object for a Swift value, which can be nil.
    private func object(of type: ExportedType, _ value: String) -> String {
        switch type {
        case .numbers(.byte): "try __object(bytes: \(value))"
        case .numbers: "try __object(numbers: \(value))"
        case .array(let element): "try __object(\"\(type.descriptor)\", \(value)) { \(object(of: element, "$0")) }"
        default: "try __object(\(value))"
        }
    }

    /// The Swift value for a new reference, which can be nil.
    private func value(of type: ExportedType, _ reference: String) -> String {
        switch type {
        case .object: "__wrapped(\(reference))"
        case .numbers(.byte): "__bytes(of: \(reference))"
        case .numbers: "__numbers(of: \(reference))"
        case .array(let element): "__elements(\(reference)) { \(value(of: element, "$0")) }"
        default: "__value(\(reference))"
        }
    }

    // MARK: Declarations

    private mutating func declaration(_ type: ExportedClass) -> [String] {
        let kind = type.isInterface ? "interface" : "class"
        var lines = ["/// The Java \(kind) \(dotted(type.name))."]
        let name = swiftName(type.path.last!)
        var members: [[String]] = []
        if type.isObject {
            let scope = classes[type.path.dropLast().joined(separator: ".")]
            var parents = [type.superclass.map { reference($0, from: scope) } ?? "JavaObject"]
            if type.isInterface { parents.append(type.protocolName) }
            // A protocol brings those that it refines.
            let interfaces = type.interfaces.compactMap { classes[$0] }
            if !type.isInterface { parents += interfaces.map(\.protocolName) }
            lines.append("public \(type.isFinal ? "final " : "")class \(name): \(parents.joined(separator: ", ")), @unchecked Sendable {")
            members.append(["override class var __type: Int32 { \(numbers[type.name]!) }"])
            members.append([
                "required init(__taking reference: UnsafeMutablePointer<\(module)_object>) { super.init(__taking: reference) }",
            ])
        } else {
            lines.append("public enum \(name) {")
        }
        let own = methods[type.name] ?? []
        let setters = Dictionary(own.filter { $0.kind == .setter }.map { ($0.ref.name, $0) }) { first, _ in first }
        for method in own where method.kind != .setter {
            members.append(
                method.isField
                    ? property(method, setter: method.kind == .getter(isStatic: false) ? setters[method.ref.name] : nil, in: type)
                    : function(method, in: type))
        }
        for (index, member) in members.enumerated() {
            if index > 0 { lines.append("") }
            lines += member.map(indented)
        }
        lines.append("}")
        return lines
    }

    private func indented(_ line: String) -> String { line.isEmpty ? line : "    " + line }

    private func shared(_ type: ExportedClass) -> String { type.isObject && !type.isFinal ? "class" : "static" }

    private mutating func function(_ method: ExportedMethod, in type: ExportedClass) -> [String] {
        let isConstructor = method.kind == .constructor
        var generic = ""
        let parameters = method.parameters.enumerated().map { index, parameter in
            var swiftType = parameterType(parameter.type, from: type)
            if index == method.genericParameter {
                generic = "<__Object: \(swiftType)>"
                swiftType = "__Object"
            }
            return "_ \(swiftName(parameter.name)): \(swiftType)\(parameter.type.isPrimitive ? "" : "?")"
        }.joined(separator: ", ")
        var lines = ["/// `\(method.signature)`"]
        let modifiers = "\(method.overrides ? "override " : "")\(method.kind == .staticMethod ? shared(type) + " " : "")"
        if isConstructor {
            lines.append("public \(modifiers)init\(generic)(\(parameters)) throws {")
        } else {
            if method.returns != nil { lines.append("@discardableResult") }
            let result = try? method.returns.map { " -> \(resultType($0, from: type))\($0.isPrimitive ? "" : "!")" } ?? ""
            lines.append(
                "public \(modifiers)func \(swiftName(swiftIdentifier(method.ref.name)))\(generic)(\(parameters)) throws\(result ?? "") {")
        }
        lines += body(method, arguments: method.parameters.map { swiftName($0.name) }, throwing: true).map(indented)
        if isConstructor {
            lines.append("    super.init(__taking: __result!)")
        }
        lines.append("}")
        return lines
    }

    private mutating func property(_ getter: ExportedMethod, setter: ExportedMethod?, in type: ExportedClass) -> [String] {
        let returns = getter.returns!
        let isStatic = getter.kind == .getter(isStatic: true)
        let swiftType = "\(resultType(returns, from: type))\(returns.isPrimitive ? "" : "!")"
        // To read a static field, Java can have to initialize its class first.
        var lines = [
            "/// `\(getter.signature)`",
            "public \(isStatic ? shared(type) + " " : "")var \(swiftName(swiftIdentifier(getter.ref.name))): \(swiftType) {",
            "    get\(isStatic ? " throws" : "") {",
        ]
        lines += body(getter, arguments: [], throwing: isStatic).map { indented(indented($0)) }
        lines.append("    }")
        if let setter {
            lines.append("    set {")
            lines += body(setter, arguments: ["newValue"], throwing: false).map { indented(indented($0)) }
            lines.append("    }")
        }
        return lines + ["}"]
    }

    /// Calls the C function, and returns what it returns. For a constructor,
    /// `__result` stays there.
    private func body(_ method: ExportedMethod, arguments values: [String], throwing: Bool) -> [String] {
        var lines: [String] = []
        // Swift would otherwise be free to let go of an object once the call
        // has its reference.
        var kept = method.takesObject ? ["self"] : []
        var arguments = method.takesObject ? ["__reference"] : []
        var closures: [String] = []
        for (index, (parameter, value)) in zip(method.parameters, values).enumerated() {
            switch parameter.type {
            case .string, .numbers:
                let helper = switch parameter.type {
                case .string: "__withText"
                case .numbers(.byte): "__withBytes"
                default: "__withNumbers"
                }
                closures.append("\(helper)(\(value)) { __data\(index), __length\(index) in")
                arguments += ["__data\(index)", "__length\(index)"]
            case .box, .array, .object:
                // Only what is no Java object yet can fail to become one.
                let made = object(of: parameter.type, value)
                lines.append("let __object\(index) = \(throwing ? made : made.replacingOccurrences(of: "try ", with: "try! "))")
                kept.append("__object\(index)")
                arguments.append("__object\(index)?.__reference")
            default: arguments.append(value)
            }
        }
        if !kept.isEmpty {
            lines.append("defer { withExtendedLifetime(\(kept.count == 1 ? kept[0] : "(\(kept.joined(separator: ", ")))")) {} }")
        }
        if throwing { lines.append("var __error = \(module)_error()") }
        var indent = ""
        let target = method.returns == nil ? "" : "let __result = "
        for (index, closure) in closures.enumerated() {
            lines.append(indent + (index == 0 ? target : "") + closure)
            indent += "    "
        }
        lines.append(
            indent + (closures.isEmpty ? target : "")
                + "\(method.cName)(\((arguments + [throwing ? "&__error" : "nil"]).joined(separator: ", ")))")
        for _ in closures {
            indent.removeLast(4)
            lines.append(indent + "}")
        }
        if throwing { lines.append("try __check(__error)") }
        guard let returns = method.returns, method.kind != .constructor else { return lines }
        switch returns {
        case .string: lines.append("return __text(__result)")
        case .numbers(.byte): lines.append("return __bytes(__result)")
        case .numbers: lines.append("return __numbers(__result)")
        case .box, .array, .object: lines.append("return \(value(of: returns, "__result"))")
        default: lines.append("return __result")
        }
        return lines
    }

    // MARK: What all types need

    private func objectSupport() -> [String] {
        let function = { (name: String) in api.methods.first { $0.kind == .support && $0.ref.name == name }?.cName }
        var parts = ["""
            /// A Java object. Its class in Swift is the one for its class in Java, or for the
            /// closest superclass that Swift has.
            ///
            /// It keeps the object in Java alive. Like there, any thread can use it, and the
            /// class of the object says whether several can at the same time.
            public class JavaObject: JavaValue, Hashable, CustomStringConvertible, @unchecked Sendable {
                let __reference: UnsafeMutablePointer<\(module)_object>

                class var __type: Int32 { -1 }

                required init(__taking reference: UnsafeMutablePointer<\(module)_object>) { __reference = reference }

                deinit { \(module)_release(__reference) }

                /// The object as one of another class, interface or Swift type, or nil if it isn't
                /// one. An interface needs this in place of `as?`.
                public func `as`<T: JavaValue>(_ type: T.Type) -> T? { T.fromJava(self) }

                /// The name of its class in Java.
                public var className: String {
                    defer { withExtendedLifetime(self) {} }
                    return __text(\(module)_class_name(__reference))!
                }

                /// Whether both are the same object, as `==` says in Java. `==` in Swift calls
                /// `equals`.
                public func isSame(as other: JavaObject) -> Bool {
                    defer { withExtendedLifetime((self, other)) {} }
                    return \(module)_same(__reference, other.__reference)
                }

                /// `String toString()`
                public func toString() throws -> String! {
                    defer { withExtendedLifetime(self) {} }
                    var error = \(module)_error()
                    let result = \(function("text")!)(__reference, &error)
                    try __check(error)
                    return __text(result)
                }

                /// `boolean equals(Object other)`
                public func equals(_ other: (any JavaValue)?) throws -> Bool {
                    let object = try __object(other)
                    defer { withExtendedLifetime((self, object)) {} }
                    var error = \(module)_error()
                    let result = \(function("equal")!)(__reference, object?.__reference, &error)
                    try __check(error)
                    return result
                }

                /// `int hashCode()`
                public func hashCode() throws -> Int32 {
                    defer { withExtendedLifetime(self) {} }
                    var error = \(module)_error()
                    let result = \(function("hash")!)(__reference, &error)
                    try __check(error)
                    return result
                }

                /// What `toString()` returns, or the name of the class if it throws.
                public var description: String { (try? toString()) ?? className }

                /// What `equals` returns, or false if it throws.
                public static func == (a: JavaObject, b: JavaObject) -> Bool { (try? a.equals(b)) ?? false }

                public func hash(into hasher: inout Hasher) { hasher.combine((try? hashCode()) ?? 0) }

                public func toJava() -> JavaObject { self }

                public class func fromJava(_ object: JavaObject) -> Self? {
                    if let same = object as? Self { return same }
                    defer { withExtendedLifetime(object) {} }
                    return __wrapped(\(module)_cast(object.__reference, __type))
                }
            }

            /// What a Java parameter of the type `Object` takes. A `String`, a number and a `Bool`
            /// become a `String`, an `Integer` and so on, with the class for exactly this type.
            public protocol JavaValue {
                /// The value as a Java object, such as an `Integer` for an `Int32`.
                func toJava() throws -> JavaObject
                /// Nil if the object is none of these.
                static func fromJava(_ object: JavaObject) -> Self?
            }

            extension String: JavaValue {
                public func toJava() throws -> JavaObject {
                    var error = \(module)_error()
                    let reference = __withText(self) { \(module)_new_string($0, $1, &error) }
                    try __check(error)
                    return JavaObject(__taking: reference!)
                }

                public static func fromJava(_ object: JavaObject) -> String? {
                    defer { withExtendedLifetime(object) {} }
                    return __text(\(module)_string(object.__reference))
                }
            }

            private func __boxed(_ kind: Character, _ bits: Int64) -> JavaObject {
                JavaObject(__taking: \(module)_box(CChar(kind.asciiValue!), bits))
            }

            private func __unboxed(_ kind: Character, _ object: JavaObject) -> Int64? {
                defer { withExtendedLifetime(object) {} }
                var bits: Int64 = 0
                return \(module)_unbox(object.__reference, &bits) == CChar(kind.asciiValue!) ? bits : nil
            }

            """]
        let boxes: [(ExportedType, String, String)] = [
            (.boolean, "self ? 1 : 0", "$0 != 0"), (.byte, "Int64(self)", "Int8(truncatingIfNeeded: $0)"),
            (.char, "Int64(self)", "UInt16(truncatingIfNeeded: $0)"), (.short, "Int64(self)", "Int16(truncatingIfNeeded: $0)"),
            (.int, "Int64(self)", "Int32(truncatingIfNeeded: $0)"), (.long, "self", "$0"),
            (.float, "Int64(bitPattern: UInt64(bitPattern))", "Float(bitPattern: UInt32(truncatingIfNeeded: $0))"),
            (.double, "Int64(bitPattern: bitPattern)", "Double(bitPattern: UInt64(bitPattern: $0))"),
        ]
        for (type, bits, value) in boxes {
            parts.append("""
                extension \(type.swiftNumber): JavaValue {
                    public func toJava() -> JavaObject { __boxed("\(type.descriptor)", \(bits)) }
                    public static func fromJava(_ object: JavaObject) -> \(type.swiftNumber)? {
                        __unboxed("\(type.descriptor)", object).map { \(value) }
                    }
                }

                """)
        }
        for (swift, interfaces) in api.valueInterfaces {
            let names = interfaces.compactMap { classes[$0]?.protocolName }
            parts.append("extension \(swift): \(names.joined(separator: ", ")) {}\n")
        }
        parts += collectionSupport(function)
        let types = api.typeNames.map { "    \(classes[$0]!.path.map(swiftName).joined(separator: ".")).self,\n" }
        parts.append("""
            /// By their numbers in C.
            private let __types: [JavaObject.Type] = [
            \(types.joined())]

            /// Takes over the reference. The object can be of a subclass that Swift has too.
            private func __wrapped<T: JavaObject>(_ reference: UnsafeMutablePointer<\(module)_object>?) -> T? {
                guard let reference else { return nil }
                let type = Int(reference.pointee.type)
                if type >= 0, let known = __types[type] as? T.Type { return known.init(__taking: reference) }
                return T(__taking: reference)
            }

            private func __value<T: JavaValue>(_ reference: UnsafeMutablePointer<\(module)_object>?) -> T? {
                reference.flatMap { T.fromJava(JavaObject(__taking: $0)) }
            }

            private func __object(_ value: (any JavaValue)?) throws -> JavaObject? { try value?.toJava() }

            private func __object(bytes: Data?) throws -> JavaObject? {
                guard bytes != nil else { return nil }
                var error = \(module)_error()
                let array = __withBytes(bytes) { \(module)_new_numbers(CChar(66), $0, $1, &error) }
                try __check(error)
                return JavaObject(__taking: array!)
            }

            private func __object<T: __Number>(numbers: [T]?) throws -> JavaObject? {
                guard numbers != nil else { return nil }
                var error = \(module)_error()
                let array = __withNumbers(numbers) { \(module)_new_numbers(T.__kind, $0, $1, &error) }
                try __check(error)
                return JavaObject(__taking: array!)
            }

            /// An array. `descriptor` says of what.
            private func __object<T>(
                _ descriptor: String, _ elements: [T]?, _ object: (T) throws -> JavaObject?
            ) throws -> JavaObject? {
                guard let elements else { return nil }
                let objects = try elements.map(object)
                defer { withExtendedLifetime(objects) {} }
                var error = \(module)_error()
                let array = \(module)_new_array(descriptor, objects.map { $0?.__reference }, Int64(objects.count), &error)
                try __check(error)
                return JavaObject(__taking: array!)
            }

            /// Takes over the reference to an array.
            private func __elements<T>(
                _ reference: UnsafeMutablePointer<\(module)_object>?,
                _ value: (UnsafeMutablePointer<\(module)_object>?) throws -> T
            ) rethrows -> [T]? {
                guard let reference else { return nil }
                defer { \(module)_release(reference) }
                var count: Int64 = 0
                guard let elements = \(module)_elements(reference, &count) else { return nil }
                defer { free(elements) }
                return try (0 ..< Int(count)).map { try value(elements[$0]) }
            }

            private func __numbers<T: __Number>(of reference: UnsafeMutablePointer<\(module)_object>?) -> [T]? {
                guard let reference else { return nil }
                defer { \(module)_release(reference) }
                return __numbers(\(module)_numbers(reference, T.__kind))
            }

            private func __bytes(of reference: UnsafeMutablePointer<\(module)_object>?) -> Data? {
                guard let reference else { return nil }
                defer { \(module)_release(reference) }
                return __bytes(\(module)_numbers(reference, CChar(66)))
            }

            """)
        return parts.joined(separator: "\n").components(separatedBy: "\n")
    }

    /// Between the collections of Swift and Java, as far as the library has them.
    private func collectionSupport(_ function: (String) -> String?) -> [String] {
        func protocolName(_ name: String) -> String? { classes[name]?.protocolName }
        var parts: [String] = []
        let iterable = protocolName("java/lang/Iterable")
        let map = protocolName("java/util/Map")
        guard iterable != nil || map != nil else { return [] }
        parts.append("""
            /// An element that isn't of the type that Swift asked for.
            private func __element<T: JavaValue>(
                _ type: T.Type, _ reference: UnsafeMutablePointer<\(module)_object>?, _ index: Int
            ) throws -> T {
                let object = reference.map { JavaObject(__taking: $0) }
                if let value = object?.as(type) { return value }
                throw JavaException(
                    classNames: ["java.lang.ClassCastException", "java.lang.RuntimeException", "java.lang.Exception",
                                 "java.lang.Throwable", "java.lang.Object"],
                    message: "element \\(index) is \\(object?.className ?? "null") and not \\(type)", stackTrace: "", object: nil)
            }

            """)
        if let iterable {
            parts.append("""
                extension \(iterable) {
                    /// The elements, in an array that is a copy. Throws if one is null or of another type.
                    public func array<T: JavaValue>(of type: T.Type) throws -> [T] {
                        let object = try toJava()
                        defer { withExtendedLifetime(object) {} }
                        var error = \(module)_error()
                        let elements = \(function("elements")!)(object.__reference, &error)
                        try __check(error)
                        var index = -1
                        return try __elements(elements) {
                            index += 1
                            return try __element(type, $0, index)
                        }!
                    }
                }

                """)
            let conformances: [(swift: String, make: String, names: [String])] = [
                ("Array", "list", ["java/lang/Iterable", "java/util/Collection", "java/util/List"]),
                ("Set", "set", ["java/lang/Iterable", "java/util/Collection", "java/util/Set"]),
            ]
            for (swift, make, names) in conformances {
                guard let maker = function(make) else { continue }
                let element = swift == "Set" ? "Element" : "Element"
                parts.append("""
                    /// A new collection in Java with these elements.
                    extension \(swift): JavaValue where Element: JavaValue {
                        public func toJava() throws -> JavaObject {
                            let elements = try __object("[Ljava/lang/Object;", Array<\(element)>(self)) { try __object($0) }
                            defer { withExtendedLifetime(elements) {} }
                            var error = \(module)_error()
                            let made = \(maker)(elements?.__reference, &error)
                            try __check(error)
                            return JavaObject(__taking: made!)
                        }

                        public static func fromJava(_ object: JavaObject) -> \(swift)? {
                            (try? object.as(\(classes["java/lang/Iterable"]!.path[0]).self)?.array(of: Element.self)).map { \(swift)($0) }
                        }
                    }

                    """)
                for name in names { if let known = protocolName(name) {
                    parts.append("extension \(swift): \(known) where Element: JavaValue {}\n")
                } }
            }
        }
        if let map, let entries = function("entries"), let maker = function("map") {
            parts.append("""
                extension \(map) {
                    /// The keys and values, in a dictionary that is a copy. Throws if one is null or of
                    /// another type.
                    public func dictionary<K: JavaValue & Hashable, V: JavaValue>(of key: K.Type, _ value: V.Type) throws -> [K: V] {
                        let object = try toJava()
                        defer { withExtendedLifetime(object) {} }
                        var error = \(module)_error()
                        let entries = \(entries)(object.__reference, &error)
                        try __check(error)
                        var result: [K: V] = [:]
                        var last: K?
                        var index = 0
                        _ = try __elements(entries) {
                            if index % 2 == 0 {
                                last = try __element(key, $0, index / 2)
                            } else {
                                result[last!] = try __element(value, $0, index / 2)
                            }
                            index += 1
                        }
                        return result
                    }
                }

                /// A new map in Java with these entries.
                extension Dictionary: JavaValue where Key: JavaValue, Value: JavaValue {
                    public func toJava() throws -> JavaObject {
                        var objects: [JavaObject] = []
                        for (key, value) in self { objects += [try key.toJava(), try value.toJava()] }
                        let entries = try __object("[Ljava/lang/Object;", objects) { $0 }
                        defer { withExtendedLifetime(entries) {} }
                        var error = \(module)_error()
                        let made = \(maker)(entries?.__reference, &error)
                        try __check(error)
                        return JavaObject(__taking: made!)
                    }

                    public static func fromJava(_ object: JavaObject) -> Dictionary? {
                        try? object.as(\(classes["java/util/Map"]!.path[0]).self)?.dictionary(of: Key.self, Value.self)
                    }
                }

                extension Dictionary: \(map) where Key: JavaValue, Value: JavaValue {}

                """)
        }
        return parts
    }

    private func support() -> String {
        let object = api.hasObjects
        return """
            /// What a Java method threw.
            public struct JavaException: Error, LocalizedError, CustomStringConvertible, Sendable {
                /// The name of its class, such as `java.io.FileNotFoundException`, and
                /// then those of its superclasses.
                public let classNames: [String]
                /// What `getMessage()` returns.
                public let message: String?
                /// What `printStackTrace()` prints.
                public let stackTrace: String
            \(object ? "    /// The exception itself, unless Swift threw it.\n    public let object: JavaObject?\n" : "")
                public var className: String { classNames[0] }

                /// Whether a Java `catch` of this class would catch it.
                public func isInstance(of className: String) -> Bool { classNames.contains(className) }

                public var description: String { message.map { "\\(className): \\($0)" } ?? className }
                public var errorDescription: String? { description }
            }

            private func __check(_ error: \(module)_error) throws {
                guard let classes = __text(error.classes) else { return }
                throw JavaException(
                    classNames: classes.split(separator: "\\n").map(String.init), message: __text(error.message),
                    stackTrace: __text(error.trace) ?? ""\(object ? ", object: __wrapped(error.object)" : ""))
            }

            private func __text(_ buffer: \(module)_buffer) -> String? {
                guard let data = buffer.data else { return nil }
                defer { free(data) }
                return String(decoding: UnsafeBufferPointer(start: data, count: Int(buffer.length)), as: UTF8.self)
            }

            private func __bytes(_ buffer: \(module)_buffer) -> Data? {
                buffer.data.map { Data(bytesNoCopy: $0, count: Int(buffer.length), deallocator: .free) }
            }

            private func __withText<Result>(_ text: String?, _ body: (UnsafePointer<UInt8>?, Int64) -> Result) -> Result {
                guard var text else { return body(nil, -1) }
                return text.withUTF8 { body($0.baseAddress, Int64($0.count)) }
            }

            private func __withBytes<Result>(_ bytes: Data?, _ body: (UnsafePointer<UInt8>?, Int64) -> Result) -> Result {
                guard let bytes else { return body(nil, -1) }
                return bytes.withUnsafeBytes { body($0.bindMemory(to: UInt8.self).baseAddress, Int64($0.count)) }
            }

            private func __withNumbers<T: __Number, Result>(
                _ numbers: [T]?, _ body: (UnsafePointer<T>?, Int64) -> Result
            ) -> Result {
                guard let numbers else { return body(nil, -1) }
                return numbers.withUnsafeBufferPointer { body($0.baseAddress, Int64($0.count)) }
            }

            private func __numbers<T: __Number>(_ buffer: \(module)_buffer) -> [T]? {
                guard let data = buffer.data else { return nil }
                defer { free(data) }
                let numbers = UnsafeRawBufferPointer(start: data, count: Int(buffer.length))
                return Array(numbers.bindMemory(to: T.self))
            }

            /// The primitive types of Java, with their letters in descriptors.
            private protocol __Number { static var __kind: CChar { get } }
            \([ExportedType.boolean, .byte, .char, .short, .int, .long, .float, .double].map {
                "extension \($0.swiftNumber): __Number { fileprivate static var __kind: CChar { \($0.descriptor.utf8.first!) } }"
            }.joined(separator: "\n"))

            """
    }
}
