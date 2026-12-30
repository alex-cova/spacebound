import Analysis
import ClassFile
import Foundation
import BuildSupport

/// Index only the application, packages reachable by component scans, and
/// declarations reached through imports and their annotation hierarchies.
public struct SpringReflection {
    let names: Set<String>
    let application: Set<String>
    let load: (String) -> ClassFile?
    private var requirements: ReflectionRequirements = [:]
    private var annotations: [String: Set<String>] = [:]
    private var visited = Set<String>()
    private var packages = Set<String>()
    private var imported = Set<String>()
    private var scanFilters: [String: (include: [ScanFilter], exclude: [ScanFilter])] = [:]

    private struct ScanFilter {
        enum Kind {
            case annotation(String)
            case assignable(String)
            case regex(String)
            case custom(String)
        }
        let kind: Kind
    }

    public init(names: Set<String>, application: Set<String>, load: @escaping (String) -> ClassFile?) {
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

    private func binaryClassName(_ descriptor: String) -> String {
        if descriptor.hasPrefix("L"), descriptor.hasSuffix(";") {
            return String(descriptor.dropFirst().dropLast())
        }
        if descriptor.hasPrefix("[") { return descriptor }
        return descriptor.replacingOccurrences(of: ".", with: "/")
    }

    private func filter(from annotation: RuntimeAnnotation) -> ScanFilter? {
        var kindName = ""
        var classNames: [String] = []
        var pattern: String?
        for member in annotation.members {
            let values: [AnnotationValue]
            if case .array(let array) = member.value { values = array } else { values = [member.value] }
            for value in values {
                switch (member.name, value) {
                case ("type", .enumConst(_, let name)): kindName = name
                case ("classes", .className(let descriptor)), ("value", .className(let descriptor)):
                    classNames.append(binaryClassName(descriptor))
                case ("pattern", .string(let text)): pattern = text
                default: break
                }
            }
        }
        switch kindName {
        case "ANNOTATION":
            guard let name = classNames.first else { return nil }
            return ScanFilter(kind: .annotation(name))
        case "ASSIGNABLE_TYPE":
            guard let name = classNames.first else { return nil }
            return ScanFilter(kind: .assignable(name))
        case "REGEX", "ASPECTJ":
            guard let pattern else { return nil }
            return ScanFilter(kind: .regex(pattern))
        case "CUSTOM":
            guard let name = classNames.first ?? pattern else { return nil }
            return ScanFilter(kind: .custom(name))
        default:
            // Spring's default filter type is ANNOTATION when omitted.
            if kindName.isEmpty, let name = classNames.first {
                return ScanFilter(kind: .annotation(name))
            }
            return nil
        }
    }

    private mutating func collectScanAnnotations(
        _ annotation: RuntimeAnnotation, into result: inout [RuntimeAnnotation],
        visited: inout Set<String>
    ) {
        if annotation.type == scan { result.append(annotation) }
        guard visited.insert(annotation.type).inserted, let metaFile = load(annotation.type) else { return }
        for meta in declared(metaFile, metaFile.attributes)
        where meta.type == scan || expanded([meta]).contains(scan)
        {
            collectScanAnnotations(meta, into: &result, visited: &visited)
        }
    }

    private mutating func scanPackages(_ file: ClassFile, _ list: [RuntimeAnnotation]) {
        for annotation in list where expanded([annotation]).contains(scan) {
            var sources: [RuntimeAnnotation] = []
            var visited = Set<String>()
            if annotation.type == scan {
                sources.append(annotation)
            } else {
                // Read alias members on a composed annotation and the actual
                // meta @ComponentScan attributes, including filter arrays.
                sources.append(annotation)
                if let metaFile = load(annotation.type) {
                    for meta in declared(metaFile, metaFile.attributes)
                    where meta.type == scan || expanded([meta]).contains(scan)
                    {
                        collectScanAnnotations(meta, into: &sources, visited: &visited)
                    }
                }
            }
            var roots: Set<String> = []
            var include: [ScanFilter] = []
            var exclude: [ScanFilter] = []
            for source in sources {
                for member in source.members {
                    let values: [AnnotationValue]
                    if case .array(let array) = member.value { values = array } else { values = [member.value] }
                    for value in values {
                        switch (member.name, value) {
                        case ("value", .string(let name)), ("basePackages", .string(let name)),
                            ("scanBasePackages", .string(let name)):
                            roots.insert(name.replacingOccurrences(of: ".", with: "/"))
                        case ("basePackageClasses", .className(let descriptor)),
                            ("scanBasePackageClasses", .className(let descriptor)):
                            let binary = binaryClassName(descriptor)
                            roots.insert(String(binary.split(separator: "/").dropLast().joined(separator: "/")))
                        case ("includeFilters", .nested(let filterAnnotation)):
                            if let filter = filter(from: filterAnnotation) { include.append(filter) }
                        case ("excludeFilters", .nested(let filterAnnotation)):
                            if let filter = filter(from: filterAnnotation) { exclude.append(filter) }
                        default:
                            break
                        }
                    }
                }
            }
            if roots.isEmpty { roots.insert(file.thisClass.split(separator: "/").dropLast().joined(separator: "/")) }
            for root in roots {
                packages.insert(root)
                let existing = scanFilters[root] ?? ([], [])
                scanFilters[root] = (existing.include + include, existing.exclude + exclude)
            }
        }
    }

    private func isAssignable(_ candidate: String, to target: String) -> Bool {
        if candidate == target { return true }
        guard let file = load(candidate) else { return false }
        var pending = [file.superClass].compactMap { $0 } + file.interfaces
        var seen = Set<String>()
        while let next = pending.popLast() {
            if next == target { return true }
            guard seen.insert(next).inserted, let parent = load(next) else { continue }
            if let superName = parent.superClass { pending.append(superName) }
            pending += parent.interfaces
        }
        return false
    }

    private mutating func filterMatches(_ filter: ScanFilter, candidate: String) -> Bool? {
        switch filter.kind {
        case .annotation(let name):
            guard let file = load(candidate) else { return nil }
            return expanded(declared(file, file.attributes)).contains(name)
        case .assignable(let name):
            return isAssignable(candidate, to: name)
        case .regex(let pattern):
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            let range = NSRange(candidate.startIndex ..< candidate.endIndex, in: candidate)
            return regex.firstMatch(in: candidate, range: range) != nil
        case .custom:
            return nil
        }
    }

    private mutating func scanAccepts(_ candidate: String, root: String) -> Bool {
        guard let filters = scanFilters[root] else { return true }
        for filter in filters.exclude {
            if filterMatches(filter, candidate: candidate) == true { return false }
        }
        if filters.include.isEmpty { return true }
        var uncertain = false
        for filter in filters.include {
            switch filterMatches(filter, candidate: candidate) {
            case .some(true): return true
            case .none: uncertain = true
            case .some(false): break
            }
        }
        return uncertain
    }

    private func isGenerated(_ name: String) -> Bool {
        name.contains("$$SpringCGLIB$$") || name.hasSuffix("__ApplicationContextInitializer")
    }

    public mutating func analyze(main: String) -> ReflectionRequirements {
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
                pending += names.filter {
                    (root.isEmpty || $0.hasPrefix(root + "/")) && scanAccepts($0, root: root)
                }.sorted()
            }
            for type in springImportedClasses(of: file) where imported.insert(type).inserted {
                visited.remove(type)
                pending.append(type)
            }
            if name == main { pending += application.filter(isGenerated).sorted() }
            if name == main || types.contains(component) || types.contains(properties) || imported.contains(name) {
                if types.contains(component) || types.contains(properties) || imported.contains(name) {
                    beanRequirements(file, types: types)
                }
            }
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

    private mutating func bindingAnnotations(_ file: ClassFile, _ attributes: [AttributeInfo]) -> [RuntimeAnnotation] {
        declared(file, attributes).filter { annotation in
            if annotation.type.hasPrefix("com/fasterxml/jackson/") || annotation.type.hasPrefix("tools/jackson/")
                || annotation.type.hasPrefix("jakarta/validation/") || annotation.type.hasPrefix("javax/validation/")
            {
                return true
            }
            let meta = expanded([annotation])
            return meta.contains("com/fasterxml/jackson/annotation/JsonTypeInfo")
                || meta.contains("com/fasterxml/jackson/annotation/JsonSubTypes")
                || meta.contains("jakarta/validation/Constraint")
                || meta.contains("javax/validation/Constraint")
        }
    }

    private func hasAnnotation(_ annotations: [RuntimeAnnotation], suffix: String) -> Bool {
        annotations.contains { $0.type.hasSuffix(suffix) || $0.type == suffix }
    }

    private mutating func validatorTypes(for annotation: RuntimeAnnotation) -> [SignatureType] {
        guard let file = load(annotation.type) else { return [] }
        var result: [SignatureType] = []
        for use in declared(file, file.attributes)
        where use.type.hasSuffix("/Constraint") || use.type.hasSuffix("/Constraint") {
            for member in use.members where member.name == "validatedBy" {
                let values: [AnnotationValue]
                if case .array(let array) = member.value { values = array } else { values = [member.value] }
                for value in values {
                    if case .className(let descriptor) = value,
                        let type = GenericSignature(descriptor)?.types.first
                    {
                        result.append(type)
                    }
                }
            }
        }
        return result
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
        let bindingInputs: Set<String> = [
            web + "RequestBody", web + "ModelAttribute", web + "RequestParam", web + "RequestHeader",
            web + "PathVariable", web + "CookieValue", web + "RequestPart",
        ]
        for (index, type) in signature.types.enumerated() where index < parameters.count {
            let annotations = expanded(parameters[index])
            if !annotations.isDisjoint(with: bindingInputs) {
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
                    let isRecord = owner.attributes.contains { $0.name == "Record" }
                    let recordComponents = (try? owner.recordComponents()) ?? []
                    let recordDescriptor: String? = isRecord && !recordComponents.isEmpty
                        ? "(" + recordComponents.map(\.descriptor).joined() + ")V" : nil
                    let constructors = owner.methods.filter { $0.name == "<init>" }
                    let noArg = constructors.first { $0.descriptor == "()V" }
                    var selectedConstructors = Set<String>()
                    if isRecord, let recordDescriptor {
                        selectedConstructors.insert(recordDescriptor)
                    } else {
                        for ctor in constructors {
                            let annotations = bindingAnnotations(owner, ctor.attributes)
                            if hasAnnotation(annotations, suffix: "/JsonCreator") { selectedConstructors.insert(ctor.descriptor) }
                        }
                        if let noArg, noArg.accessFlags & 0x0001 != 0 { selectedConstructors.insert(noArg.descriptor) }
                        if selectedConstructors.isEmpty {
                            for ctor in constructors where ctor.accessFlags & 0x0001 != 0 {
                                selectedConstructors.insert(ctor.descriptor)
                            }
                        }
                        if selectedConstructors.isEmpty { selectedConstructors = Set(constructors.map(\.descriptor)) }
                    }
                    for method in owner.methods where method.code != nil && method.name != "<clinit>" {
                        let ref = MethodRef(className: owner.thisClass, name: method.name, descriptor: method.descriptor)
                        let annotations = bindingAnnotations(owner, method.attributes)
                        if hasAnnotation(annotations, suffix: "/JsonIgnore") { continue }
                        let creator = hasAnnotation(annotations, suffix: "/JsonCreator")
                        let property = hasAnnotation(annotations, suffix: "/JsonProperty")
                        let isConstructor = method.name == "<init>"
                        guard method.accessFlags & 0x0008 == 0 || creator else { continue }
                        guard let signature = owner.genericSignature(in: method.attributes, descriptor: method.descriptor)?
                            .substituting(bindings) else { continue }
                        for child in referencedTypes(annotations) { pending.append((child, path, visited)) }
                        for annotation in annotations
                        where expanded([annotation]).contains("jakarta/validation/Constraint")
                            || expanded([annotation]).contains("javax/validation/Constraint")
                        {
                            for child in validatorTypes(for: annotation) {
                                pending.append((child, path, visited))
                            }
                        }
                        if isConstructor {
                            guard owner.thisClass == name, direction != .write,
                                selectedConstructors.contains(method.descriptor) else { continue }
                            add(.method(ref), .construction, source)
                            for argument in signature.types { pending.append((argument, path, visited)) }
                            continue
                        }
                        if creator {
                            guard direction != .write, owner.thisClass == name else { continue }
                            add(.method(ref), .invocation, source)
                            for argument in signature.types { pending.append((argument, path, visited)) }
                            continue
                        }
                        let isPublic = method.accessFlags & 0x0001 != 0
                        let isRecordAccessor = names.contains(method.name) && signature.types.isEmpty
                        if direction != .read && signature.types.isEmpty,
                            (property || isRecordAccessor
                                || (isPublic && (method.name.hasPrefix("get") || method.name.hasPrefix("is"))))
                        {
                            add(.method(ref), .invocation, source)
                            if let result = signature.result {
                                pending.append((result, path + "." + method.name, visited))
                            }
                        } else if direction != .write && signature.types.count == 1,
                            (property || (isPublic && method.name.hasPrefix("set")))
                        {
                            add(.method(ref), .invocation, source)
                            pending.append((signature.types[0], path + "." + method.name, visited))
                        }
                    }
                    for component in recordComponents {
                        if let value = owner.genericSignature(in: component.attributes, descriptor: component.descriptor)?.types.first {
                            pending.append((value.substituting(bindings), path + "." + component.name, visited))
                        }
                    }
                    for field in owner.fields where field.accessFlags & 0x0008 == 0 {
                        let annotations = bindingAnnotations(owner, field.attributes)
                        if hasAnnotation(annotations, suffix: "/JsonIgnore") { continue }
                        let property = hasAnnotation(annotations, suffix: "/JsonProperty")
                        let isPublic = field.accessFlags & 0x0001 != 0
                        guard isPublic || property else { continue }
                        add(.field(owner: owner.thisClass, name: field.name, descriptor: field.descriptor), .fieldAccess, source)
                        for child in referencedTypes(annotations) {
                            pending.append((child, path + "." + field.name, visited))
                        }
                        for annotation in annotations
                        where expanded([annotation]).contains("jakarta/validation/Constraint")
                            || expanded([annotation]).contains("javax/validation/Constraint")
                        {
                            for child in validatorTypes(for: annotation) {
                                pending.append((child, path + "." + field.name, visited))
                            }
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

public func reflectionReport(_ requirements: ReflectionRequirements) -> [[String: Any]] {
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


public func reflectionUnresolvedReport(_ sites: Set<ReflectionUnresolvedSite>) -> [[String: Any]] {
    sites.sorted {
        ($0.caller.className, $0.caller.name, $0.caller.descriptor, $0.offset, $0.operation)
            < ($1.caller.className, $1.caller.name, $1.caller.descriptor, $1.offset, $1.operation)
    }.map { site in
        [
            "caller": site.caller.className,
            "method": site.caller.name,
            "descriptor": site.caller.descriptor,
            "offset": site.offset,
            "operation": site.operation,
            "reason": site.reason,
            "uncertainty": site.reason,
            "fallback_scope": site.fallbackScope,
            "suggested_hint": site.suggestedHint,
        ]
    }
}

public func reflectionRootsByReason(_ requirements: ReflectionRequirements) -> [String: Int] {
    var counts: [String: Set<String>] = [:]
    for (requirement, origins) in requirements {
        for origin in origins {
            counts[origin.reason, default: []].insert(requirement.target.identity)
        }
    }
    var result: [String: Int] = [:]
    for (reason, targets) in counts { result[reason] = targets.count }
    return result
}
