import Analysis
import ClassFile
import Foundation

/// Index only the application, packages reachable by component scans, and
/// declarations reached through imports and their annotation hierarchies.
struct SpringReflection {
    let names: Set<String>
    let application: Set<String>
    let load: (String) -> ClassFile?
    private var requirements: ReflectionRequirements = [:]
    private var annotations: [String: Set<String>] = [:]
    private var visited = Set<String>()
    private var packages = Set<String>()
    private var imported = Set<String>()

    init(names: Set<String>, application: Set<String>, load: @escaping (String) -> ClassFile?) {
        self.names = names
        self.application = application
        self.load = load
    }

    private let component = "org/springframework/stereotype/Component"
    private let scan = "org/springframework/context/annotation/ComponentScan"
    private let properties = "org/springframework/boot/context/properties/ConfigurationProperties"
    private let web = "org/springframework/web/bind/annotation/"
    private let bean = "org/springframework/context/annotation/Bean"

    private mutating func add(_ target: ReflectionTarget, _ action: ReflectionCapability, _ origin: ReflectionOrigin) {
        requirements[ReflectionRequirement(target, action), default: []].insert(origin)
    }

    private func declared(_ file: ClassFile, _ attributes: [AttributeInfo]) -> [RuntimeAnnotation] {
        (try? runtimeAnnotations(of: attributes, pool: file.pool, source: file.thisClass)) ?? []
    }

    private mutating func expanded(_ list: [RuntimeAnnotation]) -> Set<String> {
        var result = Set<String>()
        for annotation in list {
            let name = annotation.type
            if let cached = annotations[name] {
                result.formUnion(cached)
                continue
            }
            annotations[name] = [name]
            var types: Set<String> = [name]
            if !name.hasPrefix("java/"), let file = load(name) {
                types.formUnion(expanded(declared(file, file.attributes)))
            }
            annotations[name] = types
            result.formUnion(types)
        }
        return result
    }

    private mutating func scanPackages(_ file: ClassFile, _ list: [RuntimeAnnotation]) {
        for annotation in list where expanded([annotation]).contains(scan) {
            var roots: Set<String> = []
            for member in annotation.members {
                let values: [AnnotationValue]
                if case .array(let array) = member.value { values = array } else { values = [member.value] }
                for value in values {
                    switch value {
                    case .string(let name) where ["value", "basePackages", "scanBasePackages"].contains(member.name):
                        roots.insert(name.replacingOccurrences(of: ".", with: "/"))
                    case .className(let descriptor) where ["basePackageClasses", "scanBasePackageClasses"].contains(member.name):
                        roots.insert(String(descriptor.dropFirst().split(separator: "/").dropLast().joined(separator: "/")))
                    default: break
                    }
                }
            }
            if roots.isEmpty { roots.insert(file.thisClass.split(separator: "/").dropLast().joined(separator: "/")) }
            packages.formUnion(roots)
        }
    }

    private func isGenerated(_ name: String) -> Bool {
        name.contains("$$SpringCGLIB$$") || name.hasSuffix("__ApplicationContextInitializer")
    }

    mutating func analyze(main: String) -> ReflectionRequirements {
        var pending = [main]
        var scannedPackages = Set<String>()
        while let name = pending.popLast() {
            guard visited.insert(name).inserted, let file = load(name) else { continue }
            let list = declared(file, file.attributes)
            let types = expanded(list)
            let generated = application.contains(name) && isGenerated(name)
            if generated {
                // The initializer calls the registrations, which in turn call
                // the generated definitions and suppliers. Follow those edges
                // through the normal bytecode worklist.
                let origin = ReflectionOrigin(name.contains("$$SpringCGLIB$$")
                    ? "CGLIB dispatch fallback" : "Spring AOT initializer")
                add(.type(name), .introspection, origin)
                for method in file.methods where method.code != nil && method.name != "<clinit>" {
                    let ref = MethodRef(className: name, name: method.name, descriptor: method.descriptor)
                    add(.method(ref), method.name == "<init>" ? .construction : .invocation, origin)
                }
                continue
            }
            guard name == main || types.contains(component) || types.contains(properties)
                || imported.contains(name) else { continue }
            scanPackages(file, list)
            for root in packages.subtracting(scannedPackages).sorted() {
                scannedPackages.insert(root)
                pending += names.filter { root.isEmpty || $0.hasPrefix(root + "/") }.sorted()
            }
            for type in springImportedClasses(of: file) where imported.insert(type).inserted {
                visited.remove(type)
                pending.append(type)
            }
            if name == main { pending += application.filter(isGenerated).sorted() }
            beanRequirements(file, types: types)
        }
        return requirements
    }

    private mutating func beanRequirements(_ file: ClassFile, types: Set<String>) {
        let name = file.thisClass
        add(.type(name), .introspection, .springComponent)
        let callbacks: Set<String> = [
            bean, web + "RequestMapping", web + "ExceptionHandler", web + "InitBinder", web + "ModelAttribute",
            "jakarta/annotation/PostConstruct", "jakarta/annotation/PreDestroy",
            "org/springframework/context/event/EventListener", "org/springframework/scheduling/annotation/Scheduled",
            "org/springframework/scheduling/annotation/Async", "org/springframework/transaction/annotation/Transactional",
            "org/springframework/beans/factory/annotation/Autowired", "org/springframework/beans/factory/annotation/Value",
            "jakarta/inject/Inject", "jakarta/annotation/Resource",
        ]
        let injection = callbacks.filter { $0.hasSuffix("Autowired") || $0.hasSuffix("Inject")
            || $0.hasSuffix("Value") || $0.hasSuffix("Resource") }
        for field in file.fields where !expanded(declared(file, field.attributes)).isDisjoint(with: injection) {
            add(.field(owner: name, name: field.name, descriptor: field.descriptor), .fieldAccess, .init("injection"))
        }
        var pending = [name]
        var seen = Set<String>()
        while let owner = pending.popLast() {
            guard seen.insert(owner).inserted, let declaration = load(owner) else { continue }
            pending += declaration.interfaces
            if let parent = declaration.superClass, !parent.hasPrefix("java/") { pending.append(parent) }
            for method in declaration.methods {
                let ref = MethodRef(className: owner, name: method.name, descriptor: method.descriptor)
                if method.name == "<init>" && owner == name {
                    add(.method(ref), .construction, .init("Spring constructor"))
                    continue
                }
                guard !method.name.hasPrefix("<") else { continue }
                let annotations = expanded(declared(declaration, method.attributes))
                let matches = callbacks.intersection(annotations.union(types.intersection([
                    "org/springframework/scheduling/annotation/Async", "org/springframework/transaction/annotation/Transactional",
                ])))
                guard !matches.isEmpty else { continue }
                for match in matches {
                    add(.method(ref), .invocation, .init(match, member: ref))
                }
                if owner != name {
                    for override in file.methods where override.name == method.name && override.descriptor == method.descriptor {
                        add(.method(MethodRef(className: name, name: override.name, descriptor: override.descriptor)),
                            .invocation, .init("Spring override", member: ref))
                    }
                }
                if annotations.contains(web + "RequestMapping") {
                    bindHandler(file, declaration: declaration, method: method, ref: ref, response: types.contains(web + "ResponseBody")
                        || annotations.contains(web + "ResponseBody"))
                }
            }
        }
        if types.contains(properties) {
            bind(.named(name, arguments: [], owner: nil), direction: .configuration, origin: .init("configuration properties"))
        }
    }
}

extension SpringReflection {
    private enum Direction: Hashable { case read, write, configuration }

    private func bindingAnnotations(_ file: ClassFile, _ attributes: [AttributeInfo]) -> [RuntimeAnnotation] {
        declared(file, attributes).filter {
            $0.type.hasPrefix("com/fasterxml/jackson/") || $0.type.hasPrefix("tools/jackson/")
                || $0.type.hasPrefix("jakarta/validation/") || $0.type.hasPrefix("javax/validation/")
        }
    }

    private func referencedTypes(_ annotations: [RuntimeAnnotation]) -> [SignatureType] {
        var types: [SignatureType] = []
        func collect(_ value: AnnotationValue) {
            switch value {
            case .className(let descriptor):
                if let type = GenericSignature(descriptor)?.types.first { types.append(type) }
            case .nested(let annotation): annotation.members.forEach { collect($0.value) }
            case .array(let array): array.forEach(collect)
            default: break
            }
        }
        for annotation in annotations where annotation.type.hasSuffix("/JsonSubTypes")
            || annotation.type.hasSuffix("/JsonDeserialize") || annotation.type.hasSuffix("/JsonSerialize")
            || annotation.type.hasSuffix("/Constraint")
        {
            annotation.members.forEach { collect($0.value) }
        }
        return types
    }

    private mutating func bindHandler(
        _ file: ClassFile, declaration: ClassFile, method: MethodInfo, ref: MethodRef, response: Bool
    ) {
        var hierarchy = ClassHierarchy(classes: [file.thisClass: file])
        var pending = file.interfaces + [file.superClass].compactMap { $0 }
        while let name = pending.popLast() {
            guard !hierarchy.isLoaded(name), let parent = load(name) else { continue }
            hierarchy.add(parent)
            pending += parent.interfaces + [parent.superClass].compactMap { $0 }
        }
        let signature = hierarchy.inheritedSignatures(of: file.thisClass)[ref]
            ?? declaration.genericSignature(in: method.attributes, descriptor: method.descriptor)
        guard let signature else { return }
        let parameters = (try? runtimeParameterAnnotations(of: method, in: declaration, source: ref.className)) ?? []
        for (index, type) in signature.types.enumerated() where index < parameters.count {
            let annotations = expanded(parameters[index])
            if annotations.contains(web + "RequestBody") || annotations.contains(web + "ModelAttribute") {
                bind(type, direction: .read, origin: .init("request binding", member: ref, parameter: index))
            }
        }
        if response, let result = signature.result {
            bind(result, direction: .write, origin: .init("response binding", member: ref))
        }
    }

    private mutating func bind(_ type: SignatureType, direction: Direction, origin: ReflectionOrigin) {
        var pending: [(SignatureType, String, Set<SignatureType>)] = [(type, "", [])]
        var widened = Set<String>()
        while let (type, path, parents) = pending.popLast() {
            guard !parents.contains(type) else { continue }
            let visited = parents.union([type])
            switch type {
            case .array(let element), .extends(let element), .supertype(let element):
                pending.append((element, path, visited))
            case .named(let name, let arguments, _):
                for argument in arguments { pending.append((argument, path, visited)) }
                guard !name.hasPrefix("java/"), !name.hasPrefix("org/springframework/"),
                    !name.hasPrefix("reactor/"), let file = load(name) else { continue }
                let widening = visited.count > 16
                if widening && !widened.insert(name).inserted { continue }
                let source = ReflectionOrigin(origin.reason, member: origin.member, parameter: origin.parameter,
                    property: path.isEmpty ? nil : path)
                add(.type(name), .introspection, source)
                var hierarchy = [(file, file.genericSupertypes?.bindings(for: widening ? [] : arguments) ?? [:])]
                var ancestors = Set<String>()
                while let (owner, bindings) = hierarchy.popLast() {
                    guard ancestors.insert(owner.thisClass).inserted else { continue }
                    for child in referencedTypes(bindingAnnotations(owner, owner.attributes)) {
                        pending.append((child, path, visited))
                    }
                    for parent in owner.genericSupertypes?.types ?? [] {
                        guard case .named(let parentName, let args, _) = parent.substituting(bindings),
                            !parentName.hasPrefix("java/"), let parentFile = load(parentName) else { continue }
                        hierarchy.append((parentFile, parentFile.genericSupertypes?.bindings(for: args) ?? [:]))
                    }
                    let records = (try? owner.recordComponents()) ?? []
                    let names = Set(records.map(\.name))
                    for method in owner.methods where method.code != nil && method.name != "<clinit>" {
                        let ref = MethodRef(className: owner.thisClass, name: method.name, descriptor: method.descriptor)
                        let annotations = bindingAnnotations(owner, method.attributes)
                        let creator = annotations.contains { $0.type.hasSuffix("/JsonCreator") }
                        let property = annotations.contains { $0.type.hasSuffix("/JsonProperty") }
                        guard method.accessFlags & 0x0008 == 0 || creator else { continue }
                        guard let signature = owner.genericSignature(in: method.attributes, descriptor: method.descriptor)?
                            .substituting(bindings) else { continue }
                        for child in referencedTypes(annotations) { pending.append((child, path, visited)) }
                        if method.name == "<init>" || creator, owner.thisClass == name, direction != .write {
                            add(.method(ref), method.name == "<init>" ? .construction : .invocation, source)
                            for argument in signature.types { pending.append((argument, path, visited)) }
                        } else if direction != .read && signature.types.isEmpty &&
                            (property || method.name.hasPrefix("get") || method.name.hasPrefix("is") || names.contains(method.name)) {
                            add(.method(ref), .invocation, source)
                            if let result = signature.result {
                                pending.append((result, path + "." + method.name, visited))
                            }
                        } else if direction != .write && (property || method.name.hasPrefix("set")) && signature.types.count == 1 {
                            add(.method(ref), .invocation, source)
                            pending.append((signature.types[0], path + "." + method.name, visited))
                        }
                    }
                    for field in owner.fields where field.accessFlags & 0x0008 == 0 {
                        add(.field(owner: owner.thisClass, name: field.name, descriptor: field.descriptor), .fieldAccess, source)
                        for child in referencedTypes(bindingAnnotations(owner, field.attributes)) {
                            pending.append((child, path + "." + field.name, visited))
                        }
                        if let value = owner.genericSignature(in: field.attributes, descriptor: field.descriptor)?.types.first {
                            pending.append((value.substituting(bindings), path + "." + field.name, visited))
                        }
                    }
                }
            case .primitive, .variable, .wildcard: break
            }
        }
    }
}

func reflectionReport(_ requirements: ReflectionRequirements) -> [[String: Any]] {
    requirements.keys.sorted {
        ($0.target.identity, $0.capability.rawValue) < ($1.target.identity, $1.capability.rawValue)
    }.map { requirement in
        let origins = requirements[requirement, default: []].map { origin in
            var parts = [origin.reason]
            if let member = origin.member { parts.append(ReflectionTarget.method(member).identity) }
            if let parameter = origin.parameter { parts.append("parameter \(parameter)") }
            if let property = origin.property { parts.append(property) }
            if let source = origin.source { parts.append(source) }
            if let offset = origin.offset { parts.append("offset \(offset)") }
            return parts.joined(separator: " ")
        }.sorted()
        return ["target": requirement.target.identity, "capability": requirement.capability.rawValue, "origins": origins]
    }
}
