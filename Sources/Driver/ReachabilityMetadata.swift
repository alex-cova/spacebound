import Analysis
import ClassFile
import Foundation
import BuildSupport

/// The files of reachability metadata. `reachability-metadata.json` is the
/// format since GraalVM 23, and the others are the ones before it.
enum MetadataFile: String, CaseIterable {
    case reachabilityMetadata = "reachability-metadata.json"
    case reflectConfig = "reflect-config.json"
    case proxyConfig = "proxy-config.json"
    case resourceConfig = "resource-config.json"
    case serializationConfig = "serialization-config.json"
    case jniConfig = "jni-config.json"
}

/// What one file says, and what in it Spacebound does not do.
struct ParsedMetadata {
    var hints: [ReachabilityHint] = []
    /// What was left out, and how often.
    var ignored: [String: Int] = [:]
}

/// The reachability metadata in the inputs and in the directories of
/// `configuration`: what the program and its libraries reach by reflection
/// only. `warn` gets one line for each file that has something Spacebound
/// does not do.
func reachabilityHints(
    _ inputs: [String], catalog: LazyClassCatalog?, configuration: [String] = [],
    warn: (String) -> Void = { _ in }, ignored: ([String: Int]) -> Void = { _ in }
) throws -> [ReachabilityHint] {
    var hints: [ReachabilityHint] = []
    func read(_ files: [Resource]) throws {
        for file in files {
            let base = String(file.name.split(separator: "/").last ?? "")
            guard let data = file.data, let kind = MetadataFile(rawValue: base) else { continue }
            // The name of the input, not its path, so that a build elsewhere is the same.
            let source = "\(file.root)!\(file.name)"
            let content: Any
            do {
                content = try JSONSerialization.jsonObject(with: data)
            } catch {
                throw BuildError.io("\(source) is not valid JSON: \(error.localizedDescription)")
            }
            var parsed = parseMetadata(content, as: kind)
            for index in parsed.hints.indices { parsed.hints[index].source = source }
            hints += parsed.hints
            if !parsed.ignored.isEmpty {
                let list = parsed.ignored.sorted { $0.key < $1.key }.map { "\($0.key) (\($0.value))" }
                warn("spacebound: warning: \(source): not supported, and ignored: \(list.joined(separator: ", "))")
                ignored(parsed.ignored)
            }
        }
    }
    let suffixes = MetadataFile.allCases.map { "/" + $0.rawValue }
    for input in inputs {
        let root = URL(fileURLWithPath: input).lastPathComponent
        try read(
            catalog?.resources(path: input, root: root, directory: "META-INF/native-image/", suffixes: suffixes)
                ?? ClassSource.resources(path: input, root: root, directory: "META-INF/native-image/", suffixes: suffixes))
    }
    for directory in configuration {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory, isDirectory: &isDirectory), isDirectory.boolValue
        else { throw BuildError.io("--reflection-config \(directory) is not a directory") }
        let root = URL(fileURLWithPath: directory).lastPathComponent
        let files = try ClassSource.resources(
            path: directory, root: root, suffixes: MetadataFile.allCases.map(\.rawValue))
        guard files.contains(where: { $0.data != nil }) else {
            throw BuildError.io("--reflection-config \(directory) has no metadata file")
        }
        try read(files)
    }
    return hints
}

/// Reads the content of one file. The hints have no source.
func parseMetadata(_ content: Any, as file: MetadataFile) -> ParsedMetadata {
    var parser = MetadataParser()
    switch file {
    case .reachabilityMetadata:
        guard let object = content as? [String: Any] else {
            parser.ignore("content that is not an object")
            break
        }
        for (key, value) in object.sorted(by: { $0.key < $1.key }) {
            switch key {
            case "reflection": parser.types(value)
            case "resources": parser.resources(value)
            case "bundles": parser.bundles(value)
            case "proxies": parser.proxies(value)
            case "serialization": parser.serialization(value)
            case "jni": parser.jni(value)
            case "comment", "reason": break
            default: parser.ignore("key '\(key)'")
            }
        }
    case .reflectConfig: parser.types(content)
    case .proxyConfig: parser.proxies(content)
    case .serializationConfig: parser.serialization(content)
    case .jniConfig: parser.jni(content)
    case .resourceConfig:
        guard let object = content as? [String: Any] else {
            parser.ignore("content that is not an object")
            break
        }
        for (key, value) in object.sorted(by: { $0.key < $1.key }) {
            switch key {
            // Exclusions only narrow what is packaged, and everything is.
            case "resources": parser.resources((value as? [String: Any])?["includes"] ?? value, legacyRegex: true)
            case "globs": parser.resources(value)
            case "bundles": parser.bundles(value)
            default: parser.ignore("key '\(key)'")
            }
        }
    }
    return parser.parsed
}

private struct MetadataParser {
    var parsed = ParsedMetadata()

    mutating func ignore(_ what: String, _ count: Int = 1) {
        parsed.ignored[what, default: 0] += count
    }

    /// The objects of a list; anything else in it is reported.
    private mutating func objects(_ value: Any, _ what: String) -> [[String: Any]] {
        guard let list = value as? [Any] else {
            ignore("\(what) that are not a list")
            return []
        }
        let objects = list.compactMap { $0 as? [String: Any] }
        if objects.count < list.count { ignore("\(what) that are not objects", list.count - objects.count) }
        return objects
    }

    private func condition(of entry: [String: Any]) -> String? {
        let condition = entry["condition"] as? [String: Any]
        // Both count once the class is in the program, which is at least as often.
        return (condition?["typeReached"] as? String ?? condition?["typeReachable"] as? String).map(binaryName)
    }

    mutating func types(_ value: Any, serialized: Bool = false) {
        for entry in objects(value, "types") { type(entry, serialized: serialized) }
    }

    private static var flags: [String: WritableKeyPath<ReachabilityHint, Bool>] { [
        "allDeclaredConstructors": \.allConstructors, "allPublicConstructors": \.publicConstructors,
        "allDeclaredMethods": \.allMethods, "allPublicMethods": \.publicMethods,
        "queryAllDeclaredConstructors": \.queryConstructors, "queryAllPublicConstructors": \.queryPublicConstructors,
        "queryAllDeclaredMethods": \.queryMethods, "queryAllPublicMethods": \.queryPublicMethods,
        "allDeclaredFields": \.allFields, "allPublicFields": \.publicFields,
        "allDeclaredClasses": \.relatedClasses, "allPublicClasses": \.relatedClasses,
        "allNestMembers": \.relatedClasses, "allPermittedSubclasses": \.relatedClasses,
        "unsafeAllocated": \.allocates, "serializable": \.allocates,
    ] }

    private static let otherKeys: Set<String> = [
        "type", "name", "condition", "methods", "queriedMethods", "fields", "queryOnly", "queryMethods",
        // The class file that the program holds answers these.
        "allRecordComponents", "allSigners", "comment", "reason",
    ]

    private mutating func type(_ entry: [String: Any], serialized: Bool) {
        let named = entry["type"] ?? entry["name"]
        if let form = named as? [String: Any] {
            if let interfaces = form["proxy"] {
                proxy(interfaces, condition: condition(of: entry))
            } else {
                ignore(form["lambda"] != nil ? "lambda types" : "types of another form")
            }
            return
        }
        guard var name = named as? String else {
            ignore("types without a name")
            return
        }
        // Of an array type, only the elements are classes.
        let isArray = name.hasSuffix("[]") || name.hasPrefix("[")
        if isArray {
            while name.hasSuffix("[]") { name = String(name.dropLast(2)) }
            if name.hasPrefix("[") {
                name = String(name.drop { $0 == "[" })
                guard name.hasPrefix("L"), name.hasSuffix(";") else { return }
                name = String(name.dropFirst().dropLast())
            }
            guard !primitiveNames.contains(name) else { return }
        }
        var hint = ReachabilityHint(type: binaryName(name), condition: condition(of: entry))
        guard !isArray else {
            parsed.hints.append(hint)
            return
        }
        hint.allocates = serialized
        let flags = Self.flags
        for (key, value) in entry.sorted(by: { $0.key < $1.key }) {
            if let flag = flags[key] {
                if value as? Bool == true { hint[keyPath: flag] = true }
            } else if key == "jniAccessible" {
                if value as? Bool == true { ignore("JNI access") }
            } else if !Self.otherKeys.contains(key) {
                ignore("key '\(key)'")
            }
        }
        let queryOnly = entry["queryOnly"] as? Bool == true || entry["queryMethods"] as? Bool == true
        for method in objects(entry["methods"] ?? [Any](), "methods") {
            guard let name = method["name"] as? String else {
                ignore("methods without a name")
                continue
            }
            if queryOnly {
                hint.queryMethods = true
                continue
            }
            let parameters = (method["parameterTypes"] as? [String]).map { "(" + $0.map(descriptor).joined() + ")" }
            hint.methods.append(.init(name: name, parameters: parameters))
        }
        if !objects(entry["queriedMethods"] ?? [Any](), "queried methods").isEmpty { hint.queryMethods = true }
        for field in objects(entry["fields"] ?? [Any](), "fields") {
            if let name = field["name"] as? String { hint.fields.append(name) }
        }
        parsed.hints.append(hint)
    }

    /// One proxy class, whose interfaces are in this order.
    private mutating func proxy(_ interfaces: Any, condition: String?) {
        guard let names = interfaces as? [String], !names.isEmpty else {
            ignore("proxies without interfaces")
            return
        }
        var hint = ReachabilityHint(type: "", condition: condition)
        hint.proxyInterfaces = names.map(binaryName)
        parsed.hints.append(hint)
    }

    mutating func proxies(_ value: Any) {
        guard let list = value as? [Any] else {
            ignore("proxies that are not a list")
            return
        }
        for entry in list {
            // The oldest form is the list of names alone.
            if let object = entry as? [String: Any] {
                proxy(object["interfaces"] ?? [Any](), condition: condition(of: object))
            } else {
                proxy(entry, condition: nil)
            }
        }
    }

    mutating func serialization(_ value: Any) {
        guard let object = value as? [String: Any] else {
            types(value, serialized: true)
            return
        }
        for (key, value) in object.sorted(by: { $0.key < $1.key }) {
            switch key {
            case "types": types(value, serialized: true)
            case "proxies": proxies(value)
            case "lambdaCapturingTypes":
                let count = (value as? [Any])?.count ?? 1
                if count > 0 { ignore("serialized lambdas", count) }
            default: ignore("key '\(key)'")
            }
        }
    }

    mutating func jni(_ value: Any) {
        let count = (value as? [Any])?.count ?? 1
        if count > 0 { ignore("JNI entries", count) }
    }

    /// A marker for resources of any kind. All resources of the inputs are
    /// packaged, whatever the patterns say.
    mutating func resources(_ value: Any, legacyRegex: Bool = false) {
        var patterns: [String] = []
        var found = false
        for entry in objects(value, "resources") {
            if let pattern = entry["pattern"] as? String {
                patterns.append(contentsOf: legacyRegex ? legacyRegexGlobs(pattern) : [pattern])
                found = true
            } else if let glob = entry["glob"] as? String {
                patterns.append(glob)
                found = true
            } else if entry["bundle"] != nil {
                bundle(entry["bundle"] as? String, condition: condition(of: entry))
            } else {
                ignore("resources of another form")
            }
        }
        if found { marker(patterns) }
    }

    mutating func bundles(_ value: Any) {
        for entry in objects(value, "bundles") {
            bundle(entry["name"] as? String, condition: condition(of: entry))
        }
    }

    private mutating func marker(_ patterns: [String]) {
        var hint = ReachabilityHint(type: "")
        hint.requestsResources = true
        hint.resourcePatterns = patterns
        parsed.hints.append(hint)
    }

    /// A bundle is files, or a class with public constructor.
    private mutating func bundle(_ name: String?, condition: String?) {
        guard var name else {
            ignore("bundles without a name")
            return
        }
        // A module can be named first.
        if let colon = name.firstIndex(of: ":") { name = String(name[name.index(after: colon)...]) }
        let base = binaryName(name)
        // Resource bundles are property/resource files by base name and
        // locale suffix; retain their resource entries as well as the class
        // hint used by reflection.
        marker([base + "*.properties", base + "*.class"])
        var hint = ReachabilityHint(type: base, condition: condition)
        hint.publicConstructors = true
        parsed.hints.append(hint)
    }
}

/// Older `resource-config.json` patterns are Java regular expressions.
/// Convert the common forms to resource globs without treating the whole
/// pattern as a literal filename. Unsupported regex constructs stay literal
/// and are retained by the ordinary exact-path rule.
private func legacyRegexGlobs(_ pattern: String) -> [String] {
    var text = pattern
    if text.hasPrefix("^") { text.removeFirst() }
    if text.hasSuffix("$") { text.removeLast() }
    // Expand simple top-level alternation groups into separate globs.
    if let open = text.firstIndex(of: "("),
        let close = text[text.index(after: open)...].firstIndex(of: ")")
    {
        let inside = text[text.index(after: open)..<close]
        if inside.contains("|") && !inside.contains("(") {
            let prefix = String(text[..<open])
            let suffix = String(text[text.index(after: close)...])
            return inside.split(separator: "|", omittingEmptySubsequences: false).flatMap {
                legacyRegexGlobs(prefix + String($0) + suffix)
            }
        }
    }
    var result = ""
    let chars = Array(text)
    var index = 0
    while index < chars.count {
        let c = chars[index]
        if c == "\\", index + 1 < chars.count {
            let next = chars[index + 1]
            if next == "Q" || next == "E" {
                index += 2
                continue
            }
            result.append(next)
            index += 2
            continue
        }
        if c == ".", index + 1 < chars.count, chars[index + 1] == "*" || chars[index + 1] == "+" {
            result += "**"
            index += 2
            continue
        }
        result.append(c)
        index += 1
    }
    return [result]
}

private let primitiveNames: Set<String> = [
    "boolean", "byte", "char", "short", "int", "long", "float", "double", "void",
]

private func binaryName(_ name: String) -> String { name.replacingOccurrences(of: ".", with: "/") }

/// The descriptor of a type such as `int[]` or `java.lang.String`.
private func descriptor(of type: String) -> String {
    if type.hasSuffix("[]") { return "[" + descriptor(of: String(type.dropLast(2))) }
    let primitives = [
        "boolean": "Z", "byte": "B", "char": "C", "short": "S", "int": "I", "long": "J", "float": "F", "double": "D",
        "void": "V",
    ]
    return primitives[type] ?? "L\(binaryName(type));"
}
