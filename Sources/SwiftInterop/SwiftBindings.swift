import Analysis
import Foundation
import BuildSupport

// The Swift source of a library: a class for each Java class or interface that
// Swift sees, and what all of them need.

/// The types and functions that `api` has in Swift, for the module `name`.
public func swiftSource(_ api: ExportedAPI, name: String) -> String {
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
        var lines = ["// \(SwiftPackageLayout.mark)", "import \(module)", "import Foundation", "import Dispatch"]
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
        for name in api.callbackInterfaces.sorted() {
            guard let declared = classes[name], let methods = api.interfaceMethods[name], !methods.isEmpty else { continue }
            let implName = implementationProtocolName(declared)
            var reqs: [String] = []
            for method in methods {
                let params = method.parameters.map { parameter in
                    "_ \(swiftName(parameter.name)): \(callbackParameterType(parameter.type, from: declared))"
                }.joined(separator: ", ")
                let ret = method.returns.map { " -> \(callbackResultType($0, from: declared))" } ?? ""
                reqs.append("    func \(swiftName(swiftIdentifier(method.name)))(\(params)) throws\(ret)")
            }
            lines += ["", "/// Methods a Swift object implements for \(dotted(name)).",
                      "public protocol \(implName) {"] + reqs + ["}"]
        }
        for subclass in api.subclasses {
            guard let declared = classes[subclass.baseName] else { continue }
            let implName = subclassDelegateName(declared)
            var reqs: [String] = []
            for method in subclass.methods {
                let params = method.parameters.map { parameter in
                    "_ \(swiftName(parameter.name)): \(callbackParameterType(parameter.type, from: declared))"
                }.joined(separator: ", ")
                let ret = method.returns.map { " -> \(callbackResultType($0, from: declared))" } ?? ""
                reqs.append("    func \(swiftName(swiftIdentifier(method.name)))(\(params)) throws\(ret)")
            }
            lines += ["", "/// Methods a Swift subclass of \(dotted(subclass.baseName)) overrides.",
                      "public protocol \(implName) {"] + reqs + ["}"]
        }
        let needCallbacks = !api.callbacks.isEmpty || !api.callbackInterfaces.isEmpty || !api.subclasses.isEmpty
        let callbackHelpers = needCallbacks ? callbackSupport() : []
        for name in aliases.sorted() {
            lines += ["", "public typealias \(identifier(name)) = \(defaultSpecialization(name))"]
        }
        lines.append("")
        if api.hasObjects { lines += objectSupport() }
        lines += callbackHelpers
        lines += support().components(separatedBy: "\n")
        return lines.joined(separator: "\n")
    }

    // MARK: Types

    private var genericDefaults: String { "" }

    private func defaultSpecialization(_ name: String) -> String {
        guard let type = classes[name] else { return "JavaObject" }
        let base = type.path.map(swiftName).joined(separator: ".")
        guard !type.typeParameters.isEmpty else { return base }
        let args = Array(repeating: "JavaObject", count: type.typeParameters.count).joined(separator: ", ")
        return "\(base)<\(args)>"
    }

    private mutating func referenceBase(_ name: String, from scope: ExportedClass?) -> String {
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

    /// The name of a type where `scope` uses it. A generic class is specialized
    /// with `JavaObject` unless a generic signature supplies its arguments.
    private mutating func reference(_ name: String, from scope: ExportedClass?) -> String {
        guard let type = classes[name], !type.typeParameters.isEmpty else {
            return referenceBase(name, from: scope)
        }
        let base = referenceBase(name, from: scope)
        if aliases.contains(name) { return base }
        let args = Array(repeating: "JavaObject", count: type.typeParameters.count).joined(separator: ", ")
        return "\(base)<\(args)>"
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
        let genericDeclaration: String
        if type.typeParameters.isEmpty {
            genericDeclaration = ""
        } else {
            let params = type.typeParameters.map { "\(swiftName(identifier($0))): JavaValue" }.joined(separator: ", ")
            genericDeclaration = "<\(params)>"
        }
        var members: [[String]] = []
        if type.isObject {
            let scope = classes[type.path.dropLast().joined(separator: ".")]
            var parents = [type.superclass.map { reference($0, from: scope) } ?? "JavaObject"]
            if type.isInterface { parents.append(type.protocolName) }
            // A protocol brings those that it refines.
            let interfaces = type.interfaces.compactMap { classes[$0] }
            if !type.isInterface { parents += interfaces.map(\.protocolName) }
            lines.append("public \(type.isFinal ? "final " : "")class \(name)\(genericDeclaration): \(parents.joined(separator: ", ")), @unchecked Sendable {")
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
            if method.isField {
                members.append(property(method, setter: method.kind == .getter(isStatic: false) ? setters[method.ref.name] : nil, in: type))
            } else {
                members += functionVariants(method, in: type)
            }
        }
        for subclass in api.subclasses where subclass.baseName == type.name {
            for ctor in subclass.constructors {
                guard let support = api.methods.first(where: {
                    $0.kind == .support && $0.ref.name == ctor.supportName
                }), let baseCtor = api.methods.first(where: {
                    $0.kind == .constructor && $0.owner == type.name && $0.ref.descriptor == ctor.descriptor
                }) else { continue }
                let implName = subclassDelegateName(type)
                let paramNames = baseCtor.parameters.indices.map { "arg\($0)" }
                let params = zip(baseCtor.parameters, paramNames).enumerated().map { index, pair in
                    let (base, name) = pair
                    let swiftType: String
                    if baseCtor.genericParameterTypes != nil {
                        swiftType = genericParameterType(baseCtor, index: index, in: type)
                    } else {
                        let rendered = parameterType(base.type, from: type)
                        swiftType = rendered + (base.type.isPrimitive ? "" : "?")
                    }
                    return "_ \(name): \(swiftType)"
                }.joined(separator: ", ")
                let signature = params.isEmpty
                    ? "_ delegate: any \(implName)"
                    : "_ delegate: any \(implName), \(params)"
                let id = callbackIdentifier(type.name)
                var factory = [
                    "/// A Java \(dotted(type.name)) whose overridden methods call a Swift object.",
                    "public static func withDelegate(\(signature)) throws -> Self! {",
                    "    let __handler = try __makeSubclassHandler_\(id)(delegate)",
                ]
                let values = ["__handler"] + paramNames
                factory += body(support, arguments: values, throwing: true, scope: type).map(indented)
                factory.append("}")
                members.append(factory)
            }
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

    // MARK: Generic signatures

    private func swiftPrimitive(_ code: Character) -> String? {
        switch code {
        case "Z": return "Bool"
        case "B": return "Int8"
        case "C": return "UInt16"
        case "S": return "Int16"
        case "I": return "Int32"
        case "J": return "Int64"
        case "F": return "Float"
        case "D": return "Double"
        default: return nil
        }
    }

    private mutating func renderSignatureClass(
        _ name: String, arguments: [SignatureType], from scope: ExportedClass?, parameter: Bool,
        variables: Set<String>
    ) -> String {
        guard let declared = classes[name], !declared.typeParameters.isEmpty else {
            return referenceBase(name, from: scope)
        }
        let base = referenceBase(name, from: scope)
        if aliases.contains(name) { return base }
        var rendered: [String] = []
        for index in 0 ..< declared.typeParameters.count {
            if index < arguments.count {
                let argument = arguments[index]
                switch argument {
                case .wildcard, .extends, .supertype:
                    rendered.append("JavaObject")
                case .variable(let variable):
                    rendered.append(variables.contains(variable) ? swiftName(identifier(variable)) : "JavaObject")
                default:
                    rendered.append(renderSignatureType(argument, from: scope, parameter: false, variables: variables).text)
                }
            } else {
                rendered.append("JavaObject")
            }
        }
        return "\(base)<\(rendered.joined(separator: ", "))>"
    }

    private mutating func renderSignatureType(
        _ type: SignatureType, from scope: ExportedClass?, parameter: Bool,
        variables: Set<String> = []
    ) -> (text: String, primitive: Bool) {
        switch type {
        case .primitive(let code):
            if let number = swiftPrimitive(code) { return (number, true) }
            return ("Void", true)
        case .variable(let name):
            if variables.contains(name) || scope?.typeParameters.contains(name) == true {
                return (swiftName(identifier(name)), false)
            }
            return (parameter ? "(any JavaValue)" : "JavaObject", false)
        case .array(let element):
            if case .primitive(let code) = element {
                if code == "B" { return ("Data", false) }
                if let number = swiftPrimitive(code) { return ("[\(number)]", false) }
            }
            let inner = renderSignatureType(element, from: scope, parameter: parameter, variables: variables).text
            return ("[\(inner)?]", false)
        case .named(let name, let arguments, _):
            if name == "java/lang/String" { return ("String", false) }
            if let box = ExportedType.boxes[name] { return (box.swiftNumber, false) }
            if name == "java/lang/Object" {
                return (parameter ? "(any JavaValue)" : "JavaObject", false)
            }
            if let declared = classes[name], declared.isInterface, parameter {
                return ("(any \(declared.protocolName))", false)
            }
            return (renderSignatureClass(
                name, arguments: arguments, from: scope, parameter: parameter, variables: variables), false)
        case .extends, .supertype, .wildcard:
            return ("JavaObject", false)
        }
    }

    private mutating func genericParameterType(
        _ method: ExportedMethod, index: Int, in type: ExportedClass
    ) -> String {
        if let types = method.genericParameterTypes, index < types.count {
            let variables = Set(type.typeParameters).union(method.genericTypeParameters)
            let rendered = renderSignatureType(types[index], from: type, parameter: true, variables: variables)
            return rendered.text + (rendered.primitive ? "" : "?")
        }
        let swiftType = parameterType(method.parameters[index].type, from: type)
        return swiftType + (method.parameters[index].type.isPrimitive ? "" : "?")
    }

    private mutating func genericResultType(_ method: ExportedMethod, in type: ExportedClass) -> String? {
        if method.genericParameterTypes != nil {
            guard let result = method.genericResultType else { return nil }
            let variables = Set(type.typeParameters).union(method.genericTypeParameters)
            let rendered = renderSignatureType(result, from: type, parameter: false, variables: variables)
            return rendered.text + (rendered.primitive ? "" : "!")
        }
        guard let returns = method.returns else { return nil }
        return resultType(returns, from: type) + (returns.isPrimitive ? "" : "!")
    }

    private mutating func genericFieldType(_ getter: ExportedMethod, in type: ExportedClass) -> String? {
        if let field = getter.genericFieldType {
            let rendered = renderSignatureType(
                field, from: type, parameter: false, variables: Set(type.typeParameters))
            return rendered.text + (rendered.primitive ? "" : "!")
        }
        guard let returns = getter.returns else { return nil }
        return resultType(returns, from: type) + (returns.isPrimitive ? "" : "!")
    }

    private mutating func genericElementConversion(
        _ type: SignatureType, reference: String, from scope: ExportedClass?
    ) -> String {
        switch type {
        case .array(let element):
            if case .primitive(let code) = element {
                if code == "B" { return "__bytes(of: \(reference))" }
                return "__numbers(of: \(reference))"
            }
            let inside = genericElementConversion(element, reference: "$0", from: scope)
            return "__elements(\(reference)) { \(inside) }"
        case .named, .variable, .extends, .supertype, .wildcard:
            return "__value(\(reference))"
        case .primitive:
            return "fatalError()"
        }
    }

    private func signatureUsesVariable(_ type: SignatureType, variables: Set<String>) -> Bool {
        switch type {
        case .variable(let name): return variables.contains(name)
        case .named(_, let args, let owner):
            return args.contains { signatureUsesVariable($0, variables: variables) }
                || (owner.map { signatureUsesVariable($0, variables: variables) } ?? false)
        case .array(let element): return signatureUsesVariable(element, variables: variables)
        case .extends(let bound), .supertype(let bound): return signatureUsesVariable(bound, variables: variables)
        default: return false
        }
    }

    private mutating func genericResultConversionLines(
        runtime: ExportedType, signature: SignatureType, scope: ExportedClass?, variables: Set<String>
    ) -> [String] {
        switch runtime {
        case .string: return ["return __text(__result)"]
        case .numbers(.byte): return ["return __bytes(__result)"]
        case .numbers: return ["return __numbers(__result)"]
        case .box: return ["return __value(__result)"]
        case .object:
            if signatureUsesVariable(signature, variables: variables) {
                return ["return __value(__result)"]
            }
            return ["return \(value(of: runtime, "__result"))"]
        case .array(let element):
            if case .array(let signatureElement) = signature {
                if signatureUsesVariable(signatureElement, variables: variables) {
                    return ["return __elements(__result) { \(genericElementConversion(signatureElement, reference: "$0", from: scope)) }"]
                }
                return ["return \(value(of: runtime, "__result"))"]
            }
            return ["return \(value(of: runtime, "__result"))"]
        default:
            return ["return __result"]
        }
    }

    // MARK: Callbacks

    private mutating func callbackCoreType(_ type: ExportedType, from scope: ExportedClass?) -> String {
        switch type {
        case .string: return "String"
        case .numbers(.byte): return "Data"
        case .numbers(let element): return "[\(element.swiftNumber)]"
        case .box(let primitive): return primitive.swiftNumber
        case .array(let element): return "[\(callbackCoreType(element, from: scope))?]"
        case .object("java/lang/Object"): return "JavaObject"
        case .object(let name): return reference(name, from: scope)
        default: return type.swiftNumber
        }
    }

    private mutating func callbackParameterType(_ type: ExportedType, from scope: ExportedClass?) -> String {
        let core = callbackCoreType(type, from: scope)
        return type.isPrimitive ? core : core + "?"
    }

    private mutating func callbackResultType(_ type: ExportedType, from scope: ExportedClass?) -> String {
        if type.isPrimitive { return type.swiftNumber }
        return callbackCoreType(type, from: scope) + "?"
    }

    private mutating func closureType(_ sam: ExportedSAM, scope: ExportedClass?) -> String {
        let parameters = sam.parameters.map { callbackParameterType($0.type, from: scope) }.joined(separator: ", ")
        let returns = sam.returns.map { callbackResultType($0, from: scope) } ?? "Void"
        return "(\(parameters)) throws -> \(returns)"
    }

    private func callbackIdentifier(_ name: String) -> String {
        identifier(name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "$", with: "_"))
    }

    private mutating func decodeCallbackValue(
        _ type: ExportedType, reference value: String, from scope: ExportedClass?
    ) -> String {
        switch type {
        case .string, .box:
            return "__value(\(value))"
        case .numbers(.byte):
            return "__bytes(of: \(value))"
        case .numbers:
            return "__numbers(of: \(value))"
        case .array(let element):
            let elementType = callbackParameterType(element, from: scope)
            return "__elements(\(value)) { (__e: UnsafeMutablePointer<\(module)_object>?) -> \(elementType) in \(decodeCallbackValue(element, reference: "__e", from: scope)) }"
        case .object:
            return "__wrapped(\(value))"
        default:
            return "__value(\(value))!"
        }
    }

    /// Overloads taking Swift closures in place of Java functional interfaces.
    private mutating func functionVariants(_ method: ExportedMethod, in type: ExportedClass) -> [[String]] {
        var variants = [function(method, in: type)]
        if isWaitingMethod(method) {
            let asyncVariant = asyncFunction(method, in: type)
            if !asyncVariant.isEmpty { variants.append(asyncVariant) }
        }
        guard method.genericParameter == nil,
            method.genericTypeParameters.isEmpty, !method.isField, method.kind != .setter
        else { return variants }
        let n = method.parameters.count
        guard n > 0, n <= 5 else { return variants }
        for mask in 1 ..< (1 << n) {
            var selected = Set<Int>()
            var valid = true
            var allClosures = true
            for index in 0 ..< n where mask & (1 << index) != 0 {
                if case .object(let name) = method.parameters[index].type, api.interfaceMethods[name] != nil {
                    selected.insert(index)
                    if api.callbacks[name] == nil { allClosures = false }
                } else {
                    valid = false
                    break
                }
            }
            if valid, !selected.isEmpty {
                if allClosures { variants.append(callbackFunction(method, selected: selected, in: type)) }
                variants.append(delegateFunction(method, selected: selected, in: type))
            }
        }
        return variants
    }

    private mutating func callbackFunction(
        _ method: ExportedMethod, selected: Set<Int>, in type: ExportedClass
    ) -> [String] {
        let isConstructor = method.kind == .constructor
        let parameters = method.parameters.enumerated().map { index, parameter -> String in
            let name = swiftName(parameter.name)
            if selected.contains(index), case .object(let className) = parameter.type,
                let sam = api.callbacks[className]
            {
                return "_ \(name): @escaping \(closureType(sam, scope: type))"
            }
            if method.genericParameterTypes != nil {
                return "_ \(name): \(genericParameterType(method, index: index, in: type))"
            }
            let swiftType = parameterType(parameter.type, from: type)
            return "_ \(name): \(swiftType)\(parameter.type.isPrimitive ? "" : "?")"
        }.joined(separator: ", ")
        var lines = ["/// `\(method.signature)`, with a Swift closure for a functional interface."]
        let modifiers = "\(method.overrides ? "override " : "")\(method.kind == .staticMethod ? shared(type) + " " : "")"
        if isConstructor {
            lines.append("public \(modifiers)init(\(parameters)) throws {")
        } else {
            if method.returns != nil { lines.append("@discardableResult") }
            let result = genericResultType(method, in: type).map { " -> \($0)" } ?? ""
            lines.append(
                "public \(modifiers)func \(swiftName(swiftIdentifier(method.ref.name)))(\(parameters)) throws\(result) {")
        }
        var values: [String] = []
        var prelude: [String] = []
        for (index, parameter) in method.parameters.enumerated() {
            if selected.contains(index), case .object(let className) = parameter.type {
                let helper = callbackIdentifier(className)
                let local = "__callback\(index)"
                prelude.append("let \(local) = try __makeCallback_\(helper)(\(swiftName(parameter.name)))")
                values.append(local)
            } else {
                values.append(swiftName(parameter.name))
            }
        }
        lines += prelude
        lines += body(method, arguments: values, throwing: true, scope: type)
        if isConstructor {
            lines.append("    super.init(__taking: __result!)")
        }
        lines.append("}")
        return lines
    }

    private func subclassDelegateName(_ declared: ExportedClass) -> String {
        identifier(declared.path.map { $0.replacingOccurrences(of: "`", with: "") }.joined(separator: "_") + "SubclassDelegate")
    }

    private func implementationProtocolName(_ declared: ExportedClass) -> String {
        declared.protocolName + "Delegate"
    }

    private mutating func delegateFunction(
        _ method: ExportedMethod, selected: Set<Int>, in type: ExportedClass
    ) -> [String] {
        let isConstructor = method.kind == .constructor
        let parameters = method.parameters.enumerated().map { index, parameter -> String in
            let name = swiftName(parameter.name)
            if selected.contains(index), case .object(let className) = parameter.type,
                let declared = classes[className]
            {
                return "_ \(name): any \(implementationProtocolName(declared))"
            }
            if method.genericParameterTypes != nil {
                return "_ \(name): \(genericParameterType(method, index: index, in: type))"
            }
            let swiftType = parameterType(parameter.type, from: type)
            return "_ \(name): \(swiftType)\(parameter.type.isPrimitive ? "" : "?")"
        }.joined(separator: ", ")
        var lines = ["/// `\(method.signature)`, with a Swift object implementing an interface."]
        let modifiers = "\(method.overrides ? "override " : "")\(method.kind == .staticMethod ? shared(type) + " " : "")"
        if isConstructor {
            lines.append("public \(modifiers)init(\(parameters)) throws {")
        } else {
            if method.returns != nil { lines.append("@discardableResult") }
            let result = genericResultType(method, in: type).map { " -> \($0)" } ?? ""
            lines.append(
                "public \(modifiers)func \(swiftName(swiftIdentifier(method.ref.name)))(\(parameters)) throws\(result) {")
        }
        var values: [String] = []
        var prelude: [String] = []
        for (index, parameter) in method.parameters.enumerated() {
            if selected.contains(index), case .object(let className) = parameter.type {
                let helper = callbackIdentifier(className)
                let local = "__delegate\(index)"
                prelude.append("let \(local) = try __makeDelegate_\(helper)(\(swiftName(parameter.name)))")
                values.append(local)
            } else {
                values.append(swiftName(parameter.name))
            }
        }
        lines += prelude
        lines += body(method, arguments: values, throwing: true, scope: type)
        if isConstructor {
            lines.append("    super.init(__taking: __result!)")
        }
        lines.append("}")
        return lines
    }

    private mutating func callbackSupport() -> [String] {
        var lines: [String] = []
        for name in api.callbacks.keys.sorted() {
            guard let sam = api.callbacks[name], let declared = classes[name] else { continue }
            let scope = declared
            let id = callbackIdentifier(name)
            let classType = declared.path.map(swiftName).joined(separator: ".")
            let closure = closureType(sam, scope: scope)
            let closureParams = sam.parameters.map { callbackParameterType($0.type, from: scope) }.joined(separator: ", ")
            lines += [
                "",
                "private final class __SBClosureBox_\(id) {",
                "    let function: \(closure)",
                "    init(_ function: @escaping \(closure)) { self.function = function }",
                "}",
                "",
                "private func __makeCallback_\(id)(_ function: @escaping \(closure)) throws -> \(classType) {",
                "    let box = __SBClosureBox_\(id)(function)",
                "    let context = Unmanaged.passRetained(box).toOpaque()",
                "    var error = \(module)_error()",
                "    let reference = \"\(name)\".withCString { \(module)_callback_new($0, context, __sbCallback_\(id), __sbReleaseCallback, &error) }",
                "    try __check(error)",
                "    guard let reference else { fatalError(\"callback proxy was not created\") }",
                "    return \(classType)(__taking: reference)",
                "}",
                "",
                "private func __sbCallback_\(id)(",
                "    _ context: UnsafeMutableRawPointer?, _ name: UnsafePointer<CChar>?, _ descriptor: UnsafePointer<CChar>?,",
                "    _ arguments: UnsafeMutablePointer<UnsafeMutablePointer<\(module)_object>?>?, _ count: Int64",
                ") -> UnsafeMutablePointer<\(module)_object>? {",
                "    guard let context else { return nil }",
                "    let box = Unmanaged<__SBClosureBox_\(id)>.fromOpaque(context).takeUnretainedValue()",
                "    do {",
            ]
            var arguments: [String] = []
            for (index, parameter) in sam.parameters.enumerated() {
                let local = "__a\(index)"
                let type = callbackParameterType(parameter.type, from: scope)
                let expression = decodeCallbackValue(
                    parameter.type, reference: "arguments?[\(index)]", from: scope)
                lines.append("        let \(local): \(type) = \(expression)")
                arguments.append(local)
            }
            if let returns = sam.returns {
                lines.append("        let __result = try box.function(\(arguments.joined(separator: ", ")))")
                let expression = object(of: returns, "__result")
                lines.append("        let __made: JavaObject? = \(expression)")
                lines.append("        return __callbackRetain(__made)")
            } else {
                lines.append("        _ = try box.function(\(arguments.joined(separator: ", ")))")
                lines.append("        return nil")
            }
            lines += [
                "    } catch {",
                "        let bytes = Array(String(describing: error).utf8)",
                "        bytes.withUnsafeBufferPointer { buffer in",
                "            \(module)_throw(buffer.baseAddress, Int64(buffer.count))",
                "        }",
                "        return nil",
                "    }",
                "}",
            ]
        }
        // Delegates: one Swift object implements every abstract method of an interface.
        for name in api.callbackInterfaces.sorted() {
            guard let declared = classes[name], let methods = api.interfaceMethods[name], !methods.isEmpty else { continue }
            let scope = declared
            let id = callbackIdentifier(name)
            let implName = implementationProtocolName(declared)
            let classType = defaultSpecialization(name)
            lines += [
                "",
                "private final class __SBDelegateBox_\(id) {",
                "    let object: any \(implName)",
                "    init(_ object: any \(implName)) { self.object = object }",
                "}",
                "",
                "private func __makeDelegate_\(id)(_ object: any \(implName)) throws -> \(classType) {",
                "    let box = __SBDelegateBox_\(id)(object)",
                "    let context = Unmanaged.passRetained(box).toOpaque()",
                "    var error = \(module)_error()",
                "    let reference = \"\(name)\".withCString { \(module)_callback_new($0, context, __sbDelegateCallback_\(id), __sbReleaseCallback, &error) }",
                "    try __check(error)",
                "    guard let reference else { fatalError(\"callback proxy was not created\") }",
                "    return \(classType)(__taking: reference)",
                "}",
                "",
                "private func __sbDelegateCallback_\(id)(",
                "    _ context: UnsafeMutableRawPointer?, _ name: UnsafePointer<CChar>?, _ descriptor: UnsafePointer<CChar>?,",
                "    _ arguments: UnsafeMutablePointer<UnsafeMutablePointer<\(module)_object>?>?, _ count: Int64",
                ") -> UnsafeMutablePointer<\(module)_object>? {",
                "    guard let context else { return nil }",
                "    let box = Unmanaged<__SBDelegateBox_\(id)>.fromOpaque(context).takeUnretainedValue()",
                "    let __name = name.map { String(cString: $0) } ?? \"\"",
                "    let __descriptor = descriptor.map { String(cString: $0) } ?? \"\"",
                "    do {",
                "        switch (__name, __descriptor) {",
            ]
            for method in methods {
                lines.append("        case (\"\(method.name)\", \"\(method.descriptor)\"):")
                var args: [String] = []
                for (index, parameter) in method.parameters.enumerated() {
                    let local = "__a\(index)"
                    let type = callbackParameterType(parameter.type, from: scope)
                    let expression = decodeCallbackValue(
                        parameter.type, reference: "arguments?[\(index)]", from: scope)
                    lines.append("            let \(local): \(type) = \(expression)")
                    args.append(local)
                }
                let call = "try box.object.\(swiftName(swiftIdentifier(method.name)))(\(args.joined(separator: ", ")))"
                if let returns = method.returns {
                    lines.append("            let __result = \(call)")
                    let expression = object(of: returns, "__result")
                    lines.append("            let __made: JavaObject? = \(expression)")
                    lines.append("            return __callbackRetain(__made)")
                } else {
                    lines.append("            _ = \(call)")
                    lines.append("            return nil")
                }
            }
            lines += [
                "        default:",
                "            return nil",
                "        }",
                "    } catch {",
                "        let bytes = Array(String(describing: error).utf8)",
                "        bytes.withUnsafeBufferPointer { buffer in",
                "            \(module)_throw(buffer.baseAddress, Int64(buffer.count))",
                "        }",
                "        return nil",
                "    }",
                "}",
            ]
        }
        // Subclass delegates: a generated Java adapter overrides base methods
        // and calls a handler proxy backed by the Swift delegate.
        for subclass in api.subclasses {
            guard let declared = classes[subclass.baseName] else { continue }
            let scope = declared
            let id = callbackIdentifier(subclass.baseName)
            let implName = subclassDelegateName(declared)
            let boxName = "__SBSubclassBox_\(id)"
            let makeName = "__makeSubclassHandler_\(id)"
            let callbackName = "__sbSubclassHandler_\(id)"
            lines += [
                "",
                "private final class \(boxName) {",
                "    let object: any \(implName)",
                "    init(_ object: any \(implName)) { self.object = object }",
                "}",
                "",
                "private func \(makeName)(_ object: any \(implName)) throws -> JavaObject {",
                "    let box = \(boxName)(object)",
                "    let context = Unmanaged.passRetained(box).toOpaque()",
                "    var error = \(module)_error()",
                "    let reference = \"\(subclass.handlerName)\".withCString { \(module)_callback_new($0, context, \(callbackName), __sbReleaseCallback, &error) }",
                "    try __check(error)",
                "    guard let reference else { fatalError(\"subclass handler proxy was not created\") }",
                "    return JavaObject(__taking: reference)",
                "}",
                "",
                "private func \(callbackName)(",
                "    _ context: UnsafeMutableRawPointer?, _ name: UnsafePointer<CChar>?, _ descriptor: UnsafePointer<CChar>?,",
                "    _ arguments: UnsafeMutablePointer<UnsafeMutablePointer<\(module)_object>?>?, _ count: Int64",
                ") -> UnsafeMutablePointer<\(module)_object>? {",
                "    guard let context else { return nil }",
                "    let box = Unmanaged<\(boxName)>.fromOpaque(context).takeUnretainedValue()",
                "    let __name = name.map { String(cString: $0) } ?? \"\"",
                "    let __descriptor = descriptor.map { String(cString: $0) } ?? \"\"",
                "    do {",
                "        switch (__name, __descriptor) {",
            ]
            for method in subclass.methods {
                lines.append("        case (\"\(method.name)\", \"\(method.descriptor)\"):")
                var args: [String] = []
                for (index, parameter) in method.parameters.enumerated() {
                    let local = "__a\(index)"
                    let type = callbackParameterType(parameter.type, from: scope)
                    let expression = decodeCallbackValue(
                        parameter.type, reference: "arguments?[\(index)]", from: scope)
                    lines.append("            let \(local): \(type) = \(expression)")
                    args.append(local)
                }
                let call = "try box.object.\(swiftName(swiftIdentifier(method.name)))(\(args.joined(separator: ", ")))"
                if let returns = method.returns {
                    lines.append("            let __result = \(call)")
                    let expression = object(of: returns, "__result")
                    lines.append("            let __made: JavaObject? = \(expression)")
                    lines.append("            return __callbackRetain(__made)")
                } else {
                    lines.append("            _ = \(call)")
                    lines.append("            return nil")
                }
            }
            lines += [
                "        default:",
                "            return nil",
                "        }",
                "    } catch {",
                "        let bytes = Array(String(describing: error).utf8)",
                "        bytes.withUnsafeBufferPointer { buffer in",
                "            \(module)_throw(buffer.baseAddress, Int64(buffer.count))",
                "        }",
                "        return nil",
                "    }",
                "}",
            ]
        }
        return lines
    }

    private func isWaitingMethod(_ method: ExportedMethod) -> Bool {
        guard method.kind == .method || method.kind == .staticMethod else { return false }
        let owner = method.ref.className
        let name = method.ref.name
        if name.hasPrefix("await") || name.hasPrefix("wait") { return true }
        if ["join", "sleep", "take", "put", "lock", "lockInterruptibly", "acquire",
            "acquireUninterruptibly", "read", "readLine", "readFully", "write", "flush",
            "connect", "accept"].contains(name) { return true }
        if ["get", "getNow", "poll", "offer", "tryLock", "tryAcquire"].contains(name) {
            return owner.contains("concurrent") || owner.contains("Future") || owner.contains("Blocking")
                || owner.contains("Queue") || owner.contains("Lock") || owner.contains("Semaphore")
                || owner.contains("Socket") || owner.contains("Channel")
        }
        return false
    }

    private mutating func asyncFunction(_ method: ExportedMethod, in type: ExportedClass) -> [String] {
        guard !method.isField, method.kind == .method || method.kind == .staticMethod,
            method.genericParameter == nil, method.genericParameterTypes == nil,
            method.genericTypeParameters.isEmpty
        else { return [] }
        for parameter in method.parameters {
            if case .object(let name) = parameter.type, api.callbacks[name] != nil { return [] }
        }
        let parameters = method.parameters.enumerated().map { index, parameter in
            "_ \(swiftName(parameter.name)): \(genericParameterType(method, index: index, in: type))"
        }.joined(separator: ", ")
        let returns = genericResultType(method, in: type)
        let result = returns.map { " -> \($0)" } ?? ""
        let continuationType: String
        if let returns {
            continuationType = returns.hasSuffix("!") ? String(returns.dropLast()) + "?" : returns
        } else {
            continuationType = "Void"
        }
        let modifiers = "\(method.overrides ? "override " : "")\(method.kind == .staticMethod ? shared(type) + " " : "")"
        let target = method.kind == .staticMethod ? "Self" : "self"
        let name = swiftName(swiftIdentifier(method.ref.name))
        let args = method.parameters.map { swiftName($0.name) }.joined(separator: ", ")
        let call = "try \(target).\(name)(\(args))"
        var lines = ["/// `\(method.signature)`", "/// Waits without blocking the Swift cooperative executor."]
        if returns != nil { lines.append("@discardableResult") }
        lines.append("public \(modifiers)func \(name)(\(parameters)) async throws\(result) {")
        lines.append("    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<\(continuationType), Error>) in")
        lines.append("        DispatchQueue.global().async {")
        lines.append("            do {")
        if returns != nil {
            lines.append("                let __value = \(call)")
            lines.append("                continuation.resume(returning: __value)")
        } else {
            lines.append("                _ = \(call)")
            lines.append("                continuation.resume(returning: ())")
        }
        lines.append("            } catch {")
        lines.append("                continuation.resume(throwing: error)")
        lines.append("            }")
        lines.append("        }")
        lines.append("    }")
        lines.append("}")
        return lines
    }

    private mutating func function(_ method: ExportedMethod, in type: ExportedClass) -> [String] {
        let isConstructor = method.kind == .constructor
        var generic = ""
        if !method.genericTypeParameters.isEmpty {
            let params = method.genericTypeParameters.map {
                "\(swiftName(identifier($0))): JavaValue"
            }.joined(separator: ", ")
            generic = "<\(params)>"
        }
        let parameters = method.parameters.enumerated().map { index, parameter in
            if method.genericParameterTypes != nil {
                return "_ \(swiftName(parameter.name)): \(genericParameterType(method, index: index, in: type))"
            }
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
            let result = genericResultType(method, in: type).map { " -> \($0)" } ?? ""
            lines.append(
                "public \(modifiers)func \(swiftName(swiftIdentifier(method.ref.name)))\(generic)(\(parameters)) throws\(result) {")
        }
        lines += body(method, arguments: method.parameters.map { swiftName($0.name) }, throwing: true, scope: type).map(indented)
        if isConstructor {
            lines.append("    super.init(__taking: __result!)")
        }
        lines.append("}")
        return lines
    }

    private mutating func property(_ getter: ExportedMethod, setter: ExportedMethod?, in type: ExportedClass) -> [String] {
        let returns = getter.returns!
        let isStatic = getter.kind == .getter(isStatic: true)
        let swiftType = genericFieldType(getter, in: type)
            ?? "\(resultType(returns, from: type))\(returns.isPrimitive ? "" : "!")"
        // To read a static field, Java can have to initialize its class first.
        var lines = [
            "/// `\(getter.signature)`",
            "public \(isStatic ? shared(type) + " " : "")var \(swiftName(swiftIdentifier(getter.ref.name))): \(swiftType) {",
            "    get\(isStatic ? " throws" : "") {",
        ]
        lines += body(getter, arguments: [], throwing: isStatic, scope: type).map { indented(indented($0)) }
        lines.append("    }")
        if let setter {
            lines.append("    set {")
            lines += body(setter, arguments: ["newValue"], throwing: false, scope: type).map { indented(indented($0)) }
            lines.append("    }")
        }
        return lines + ["}"]
    }

    /// Calls the C function, and returns what it returns. For a constructor,
    /// `__result` stays there.
    private mutating func body(
        _ method: ExportedMethod, arguments values: [String], throwing: Bool, scope: ExportedClass?
    ) -> [String] {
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
        if method.kind != .constructor, method.kind != .setter,
            let returns = method.returns,
            let field = method.genericFieldType ?? method.genericResultType,
            method.genericParameterTypes != nil || method.genericFieldType != nil && method.isField
        {
            if case .primitive("V") = field { return lines }
            let variables = Set(scope?.typeParameters ?? []).union(method.genericTypeParameters)
            lines += genericResultConversionLines(
                runtime: returns, signature: field, scope: scope, variables: variables)
            return lines
        }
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
            public protocol JavaValue: Sendable {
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
        let types = api.typeNames.map { "    \(defaultSpecialization($0)).self,\n" }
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
        let retainHelper = api.callbackInterfaces.isEmpty ? "" : """
            private func __callbackRetain(_ object: JavaObject?) -> UnsafeMutablePointer<\(module)_object>? {
                guard let object else { return nil }
                return \(module)_retain(object.__reference)
            }

            private func __sbReleaseCallback(_ context: UnsafeMutableRawPointer?) {
                guard let context else { return }
                Unmanaged<AnyObject>.fromOpaque(context).release()
            }

            """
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

            \(retainHelper)private func __check(_ error: \(module)_error) throws {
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
