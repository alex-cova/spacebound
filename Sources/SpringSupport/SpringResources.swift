import Analysis
import ClassFile
import Foundation

/// The resource/index interface Spring needs, implemented by the driver's
/// lazy catalog without making the Spring support target depend on the driver.
public protocol SpringCatalog: AnyObject {
    func indexedBinaryNames() -> [String]
    func springResources(path: String, root: String, directory: String, suffixes: [String]) throws -> [Resource]
}
import BuildSupport

/// Classes that Spring names in the metadata resources of the inputs.
/// `META-INF/spring.factories` maps a factory interface to its implementations;
/// `META-INF/spring/*.imports` lists auto-configuration classes. Nothing in the
/// bytecode names these classes, so the reachability search keeps them for the
/// framework that reads the files.
public struct SpringResources: Sendable {
    /// Factory interface (binary name) -> implementation classes (binary name).
    public var factories: [String: [String]] = [:]
    /// Resource stem (dotted, without `.imports`) -> classes (binary name).
    public var imports: [String: [String]] = [:]
    /// `META-INF/spring-autoconfigure-metadata.properties` entries, by dotted class.
    public var conditions: [String: [String: String]] = [:]
}

public func loadSpringResources(
    _ inputs: [String], catalog: (any SpringCatalog)?
) -> SpringResources {
    var result = SpringResources()
    let indexed = Set(catalog?.indexedBinaryNames() ?? [])
    func className(_ dotted: String) -> String {
        let simple = binaryName(dotted)
        if indexed.isEmpty || indexed.contains(simple) { return simple }
        let parts = dotted.split(separator: ".")
        if parts.count >= 2 {
            for classParts in 2 ... parts.count {
                let packageParts = parts.count - classParts
                let package = parts[..<packageParts].joined(separator: "/")
                let name = parts[packageParts...].joined(separator: "$")
                let candidate = package.isEmpty ? name : package + "/" + name
                if indexed.contains(candidate) { return candidate }
            }
        }
        return simple
    }
    for input in inputs {
        let factoryFiles = (try? catalog?.springResources(
            path: input, root: "", directory: "META-INF/", suffixes: ["/spring.factories"]))
            ?? (try? ClassSource.resources(
                path: input, root: "", directory: "META-INF/", suffixes: ["/spring.factories"]))
            ?? []
        for file in factoryFiles {
            guard let data = file.data else { continue }
            let properties = parseProperties(String(decoding: data, as: UTF8.self))
            for (factory, value) in properties {
                let key = className(factory)
                for name in value.split(separator: ",") {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { continue }
                    result.factories[key, default: []].append(className(trimmed))
                }
            }
        }
        let importFiles = (try? catalog?.springResources(
            path: input, root: "", directory: "META-INF/spring/", suffixes: [".imports"]))
            ?? (try? ClassSource.resources(
                path: input, root: "", directory: "META-INF/spring/", suffixes: [".imports"]))
            ?? []
        for file in importFiles {
            guard let data = file.data else { continue }
            let prefix = "META-INF/spring/"
            guard file.name.hasPrefix(prefix), file.name.hasSuffix(".imports") else { continue }
            let stem = String(file.name.dropFirst(prefix.count).dropLast(".imports".count))
            for raw in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
                let line = String(raw)
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
                let name = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first
                    .map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !name.isEmpty else { continue }
                result.imports[stem, default: []].append(className(name))
            }
        }
        let metadataFiles = (try? catalog?.springResources(
            path: input, root: "", directory: "META-INF/",
            suffixes: ["/spring-autoconfigure-metadata.properties"]))
            ?? (try? ClassSource.resources(
                path: input, root: "", directory: "META-INF/",
                suffixes: ["/spring-autoconfigure-metadata.properties"]))
            ?? []
        for file in metadataFiles {
            guard let data = file.data else { continue }
            for (key, value) in parseProperties(String(decoding: data, as: UTF8.self)) {
                guard let dot = key.lastIndex(of: ".") else { continue }
                let className = String(key[..<dot])
                let attribute = String(key[key.index(after: dot)...])
                result.conditions[className, default: [:]][attribute] = value
            }
        }
    }
    for key in result.factories.keys {
        result.factories[key] = Array(Set(result.factories[key]!)).sorted()
    }
    for key in result.imports.keys {
        result.imports[key] = Array(Set(result.imports[key]!)).sorted()
    }
    return result
}

private func binaryName(_ name: String) -> String {
    name.replacingOccurrences(of: ".", with: "/")
}

/// The classes that a class names in a `.properties` file beside it, which has
/// its name: interfaces, each with the classes to make for it. The library of
/// Spring for SOAP does so, for instance. They are needed once the class is.
public func neighborHints(
    _ inputs: [String], names: Set<String>, catalog: SpringCatalog?
) -> [ReachabilityHint] {
    var hints: [ReachabilityHint] = []
    let suffix = ".properties"
    for input in inputs {
        let files = (try? catalog?.springResources(path: input, root: "", directory: "", suffixes: [suffix]))
            ?? (try? ClassSource.resources(path: input, root: "", directory: "", suffixes: [suffix])) ?? []
        for file in files {
            let owner = String(file.name.dropLast(suffix.count))
            guard names.contains(owner), let data = file.data else { continue }
            for (key, value) in parseProperties(String(decoding: data, as: UTF8.self)) where names.contains(binaryName(key)) {
                for name in value.split(separator: ",") {
                    let type = binaryName(name.trimmingCharacters(in: .whitespacesAndNewlines))
                    guard names.contains(type) else { continue }
                    var hint = ReachabilityHint(type: type, condition: owner)
                    hint.allConstructors = true
                    hints.append(hint)
                }
            }
        }
    }
    return hints
}

/// `java.util.Properties`-style lines: comments, continuation lines with a
/// trailing backslash, and `key=value`. Spring's files use no escapes in
/// class names or keys.
private func parseProperties(_ text: String) -> [(String, String)] {
    var result: [(String, String)] = []
    var current = ""
    for raw in text.split(whereSeparator: \.isNewline) {
        let line = String(raw)
        if current.isEmpty {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("!") { continue }
        }
        if line.hasSuffix("\\") {
            current += line.dropLast()
            continue
        }
        let full = current + line
        current = ""
        guard let equal = full.firstIndex(where: { $0 == "=" || $0 == ":" }) else { continue }
        let key = full[..<equal].trimmingCharacters(in: .whitespaces)
        var value = full[full.index(after: equal)...].trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("\\") { value = String(value.dropFirst()) }
        if !key.isEmpty { result.append((key, value)) }
    }
    if !current.isEmpty {
        if let equal = current.firstIndex(where: { $0 == "=" || $0 == ":" }) {
            let key = current[..<equal].trimmingCharacters(in: .whitespaces)
            let value = current[current.index(after: equal)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { result.append((key, value)) }
        }
    }
    return result
}

/// The conditions that Spring Boot records for an auto-configuration and that
/// depend only on what the inputs provide. Returns false only when the class
/// is definitely not selected on the JVM.
public func springBootConfigurationIsPossible(
    _ binaryName: String, resources: SpringResources,
    hasClass: (String) -> Bool, hasServlet: Bool, hasReactive: Bool
) -> Bool {
    let dotted = binaryName.replacingOccurrences(of: "/", with: ".")
    let attributes = resources.conditions[dotted] ?? [:]
    func present(_ name: String) -> Bool {
        let binary = binaryNameFix(name)
        return hasClass(binary)
    }
    if let value = attributes["ConditionalOnClass"] {
        for name in value.split(separator: ",") {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !present(trimmed) { return false }
        }
    }
    if let value = attributes["ConditionalOnMissingClass"] {
        for name in value.split(separator: ",") {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, present(trimmed) { return false }
        }
    }
    if let value = attributes["ConditionalOnWebApplication"]?.trimmingCharacters(in: .whitespaces) {
        if value == "REACTIVE" && !hasReactive { return false }
        if value == "SERVLET" && !hasServlet { return false }
        if value.isEmpty && !hasServlet && !hasReactive { return false }
    }
    return true
}

private func binaryNameFix(_ name: String) -> String {
    name.replacingOccurrences(of: ".", with: "/")
}

/// Methods on a configuration class that Spring invokes by reflection rather
/// than through an interface call.
private let springEntryPointAnnotations: Set<String> = [
    "org/springframework/context/annotation/Bean",
    "org/springframework/context/annotation/Lookup",
    "org/springframework/beans/factory/annotation/Autowired",
    "org/springframework/beans/factory/annotation/Value",
    "org/springframework/context/event/EventListener",
    "org/springframework/scheduling/annotation/Scheduled",
    "jakarta/annotation/PostConstruct",
    "jakarta/annotation/PreDestroy",
]

public func springEntryPointMethods(of classFile: ClassFile) -> [ReachabilityHint.Method] {
    var result: [ReachabilityHint.Method] = []
    let source = classFile.thisClass
    for method in classFile.methods where method.name != "<init>" && method.name != "<clinit>" {
        let annotations = (try? runtimeAnnotations(of: method.attributes, pool: classFile.pool, source: source)) ?? []
        guard annotations.contains(where: { springEntryPointAnnotations.contains($0.type) }) else { continue }
        let parameters = String(method.descriptor.prefix { $0 != ")" }) + ")"
        result.append(.init(name: method.name, parameters: parameters))
    }
    return result
}

/// Spring framework hints derived from `spring.factories`, `.imports` files,
/// and auto-configuration metadata. Shared by `build` and `lib`/pack
/// precompilation so both retain the same reflected classes.
public func springReachabilityHints(
    inputs: [String], catalog: (any SpringCatalog)?,
    provided: (String) -> Bool,
    classFile: (String) -> ClassFile?
) -> [ReachabilityHint] {
    let resources = loadSpringResources(inputs, catalog: catalog)
    let hasServlet = provided("jakarta/servlet/Servlet") || provided("javax/servlet/Servlet")
    let hasReactive = provided("reactor/core/publisher/Flux")
        || provided("org/springframework/web/reactive/DispatcherHandler")
    let importReader = "org/springframework/boot/context/annotation/ImportCandidates"
    var hints: [ReachabilityHint] = []
    // A factory implementation is needed only when code asks for its factory
    // type: the type's class literal is in that code, while the
    // implementations are only in the resource.
    for key in resources.factories.keys.sorted() {
        for name in resources.factories[key] ?? [] {
            var hint = ReachabilityHint(type: name, condition: key)
            hint.allConstructors = true
            hint.allMethods = true
            hints.append(hint)
        }
    }
    func configurationPossible(_ name: String) -> Bool {
        springBootConfigurationIsPossible(
            name, resources: resources, hasClass: provided,
            hasServlet: hasServlet, hasReactive: hasReactive)
    }
    for stem in resources.imports.keys.sorted() where !stem.contains(".test.") {
        let listed = resources.imports[stem] ?? []
        for name in listed where provided(name) {
            var hint = ReachabilityHint(type: name, condition: importReader)
            hint.presentOnly = true
            hints.append(hint)
        }
        var pending = listed.filter(configurationPossible)
        var configurations = Set<String>()
        while let name = pending.popLast() {
            guard configurations.insert(name).inserted, provided(name), configurationPossible(name)
            else { continue }
            guard let file = classFile(name) else { continue }
            let entryPoints = springEntryPointMethods(of: file)
            for imported in springImportedClasses(of: file) where provided(imported) {
                pending.append(imported)
            }
            let nested = file.memberClasses.filter { member in
                guard provided(member), !configurations.contains(member),
                    configurationPossible(member), let memberFile = classFile(member)
                else { return false }
                let nestedAnnotations = (try? runtimeAnnotations(
                    of: memberFile.attributes, pool: memberFile.pool, source: member)) ?? []
                let isConfiguration = nestedAnnotations.contains { annotation in
                    [
                        "org/springframework/context/annotation/Configuration",
                        "org/springframework/boot/autoconfigure/AutoConfiguration",
                        "org/springframework/context/annotation/Import",
                        "org/springframework/context/annotation/ImportResource",
                        "org/springframework/stereotype/Component",
                    ].contains(annotation.type)
                }
                return isConfiguration || !springEntryPointMethods(of: memberFile).isEmpty
            }
            pending += nested
            var hint = ReachabilityHint(type: name, condition: importReader)
            hint.allConstructors = true
            hint.methods = entryPoints
            hints.append(hint)
        }
    }
    return hints
}

/// Classes named by `@Import` on a configuration class.
public func springImportedClasses(of classFile: ClassFile) -> [String] {
    let annotations = (try? runtimeAnnotations(
        of: classFile.attributes, pool: classFile.pool, source: classFile.thisClass)) ?? []
    func collect(_ value: AnnotationValue, into result: inout [String]) {
        switch value {
        case .className(let descriptor):
            let element = descriptor.drop { $0 == "[" }
            if element.hasPrefix("L"), element.hasSuffix(";") {
                result.append(String(element.dropFirst().dropLast()))
            }
        case .nested(let annotation):
            for member in annotation.members { collect(member.value, into: &result) }
        case .array(let values):
            for item in values { collect(item, into: &result) }
        default:
            break
        }
    }
    var result: [String] = []
    for annotation in annotations where annotation.type == "org/springframework/context/annotation/Import" {
        for member in annotation.members { collect(member.value, into: &result) }
    }
    return result
}
