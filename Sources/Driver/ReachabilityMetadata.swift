import Analysis
import ClassFile
import Foundation

/// The reachability metadata in the inputs: what the program and its libraries
/// reach by reflection only. `reachability-metadata.json` is the format since
/// GraalVM 23, and `reflect-config.json` the one before.
func reachabilityHints(_ inputs: [String], catalog: LazyClassCatalog?) throws -> [ReachabilityHint] {
    var hints: [ReachabilityHint] = []
    let names = ["/reachability-metadata.json", "/reflect-config.json"]
    for input in inputs {
        let files = try catalog?.resources(path: input, root: "", directory: "META-INF/native-image/", suffixes: names)
            ?? ClassSource.resources(path: input, root: "", directory: "META-INF/native-image/", suffixes: names)
        for file in files {
            guard let data = file.data else { continue }
            let content: Any
            do {
                content = try JSONSerialization.jsonObject(with: data)
            } catch {
                throw BuildError.io("\(input): \(file.name) is not valid JSON: \(error.localizedDescription)")
            }
            let entries = (content as? [String: Any])?["reflection"] ?? content
            for case let entry as [String: Any] in entries as? [Any] ?? [] {
                if let hint = ReachabilityHint(entry) { hints.append(hint) }
            }
        }
        let mailcaps = try catalog?.resources(path: input, root: "", directory: "META-INF/", suffixes: mailcapNames)
            ?? ClassSource.resources(path: input, root: "", directory: "META-INF/", suffixes: mailcapNames)
        for file in mailcaps { hints += contentHandlers(in: file.data ?? Data()) }
    }
    return hints
}

private let mailcapNames = ["/mailcap", "/mailcap.default", "/jakarta.mailcap", "/jakarta.mailcap.default"]

/// The classes in a `mailcap` file, which says for each type of content how a
/// program shows or reads it. JavaMail and other users of the activation
/// framework make the objects by these names.
func contentHandlers(in data: Data) -> [ReachabilityHint] {
    var hints: [ReachabilityHint] = []
    for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) where line.first != "#" {
        for field in line.split(separator: ";") {
            let parts = field.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, parts[0].hasPrefix("x-java-"), parts[1].contains(".") else { continue }
            for framework in ["jakarta", "javax"] {
                var hint = ReachabilityHint(
                    type: binaryName(parts[1]), condition: "\(framework)/activation/MailcapCommandMap")
                hint.publicConstructors = true
                hints.append(hint)
            }
        }
    }
    return hints
}

extension ReachabilityHint {
    /// Nil for a type that the program does not have as a class file, such as
    /// a proxy, a lambda or an array.
    init?(_ entry: [String: Any]) {
        guard let type = entry["type"] as? String ?? entry["name"] as? String, !type.hasSuffix("]") else { return nil }
        let condition = entry["condition"] as? [String: Any]
        self.init(
            type: binaryName(type),
            condition: (condition?["typeReached"] as? String ?? condition?["typeReachable"] as? String).map(binaryName))
        func isSet(_ key: String) -> Bool { entry[key] as? Bool == true }
        allConstructors = isSet("allDeclaredConstructors")
        publicConstructors = isSet("allPublicConstructors")
        allMethods = isSet("allDeclaredMethods")
        publicMethods = isSet("allPublicMethods")
        for case let method as [String: Any] in entry["methods"] as? [Any] ?? [] {
            guard let name = method["name"] as? String else { continue }
            let parameters = (method["parameterTypes"] as? [String]).map { "(" + $0.map(descriptor).joined() + ")" }
            methods.append(Method(name: name, parameters: parameters))
        }
    }
}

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
