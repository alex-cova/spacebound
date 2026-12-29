import Analysis
import ClassFile
import Foundation
import BuildSupport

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
            let object = content as? [String: Any]
            let entries = object?["reflection"] ?? content
            for case let entry as [String: Any] in entries as? [Any] ?? [] {
                if var hint = ReachabilityHint(entry) {
                    hint.source = file.name
                    hints.append(hint)
                }
            }
            if let resources = object?["resources"] as? [Any], !resources.isEmpty {
                var marker = ReachabilityHint(type: "")
                marker.source = file.name
                marker.requestsResources = true
                for case let resource as [String: Any] in resources {
                    if let pattern = resource["pattern"] as? String {
                        marker.resourcePatterns.append(pattern)
                    }
                }
                hints.append(marker)
            }
            if let proxies = object?["proxies"] as? [Any], !proxies.isEmpty {
                var marker = ReachabilityHint(type: "")
                marker.source = file.name
                for case let proxy as [String: Any] in proxies {
                    for case let interface as String in proxy["interfaces"] as? [String] ?? [] {
                        marker.proxyInterfaces.append(binaryName(interface))
                    }
                }
                if !marker.proxyInterfaces.isEmpty { hints.append(marker) }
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
        queryConstructors = isSet("queryAllDeclaredConstructors")
        queryPublicConstructors = isSet("queryAllPublicConstructors")
        queryMethods = isSet("queryAllDeclaredMethods")
        queryPublicMethods = isSet("queryAllPublicMethods")
        allFields = isSet("allDeclaredFields")
        publicFields = isSet("allPublicFields")
        for case let method as [String: Any] in entry["methods"] as? [Any] ?? [] {
            guard let name = method["name"] as? String else { continue }
            let parameters = (method["parameterTypes"] as? [String]).map { "(" + $0.map(descriptor).joined() + ")" }
            let queryOnly = isSet("queryOnly") || isSet("queryMethods")
            if queryOnly {
                queryMethods = true
                continue
            }
            methods.append(Method(name: name, parameters: parameters))
        }
        for case let field as [String: Any] in entry["fields"] as? [Any] ?? [] {
            if let name = field["name"] as? String { fields.append(name) }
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
