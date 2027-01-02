import Analysis
import Foundation

/// What the reachability metadata of a build asks for, and what of it is not done.
struct MetadataSummary: Equatable {
    var types = 0
    var methods = 0
    var fields = 0
    var resourcePatterns = 0
    var proxies = 0
    /// What is not supported, and how often.
    var unsupported: [String: Int] = [:]

    init(hints: [ReachabilityHint], unsupported: [String: Int]) {
        types = Set(hints.lazy.map(\.type).filter { !$0.isEmpty }).count
        for hint in hints {
            methods += hint.methods.count
            fields += hint.fields.count
            resourcePatterns += hint.resourcePatterns.count
            if !hint.proxyInterfaces.isEmpty { proxies += 1 }
        }
        self.unsupported = unsupported.filter { $0.value > 0 }
    }

    /// For `--stats-json`.
    var requirements: [String: Int] {
        [
            "reflection_types": types, "reflection_methods": methods, "reflection_fields": fields,
            "resource_patterns": resourcePatterns, "proxies": proxies,
        ]
    }

    /// The line that a build of an ahead-of-time processed application prints.
    var line: String {
        let refused = unsupported.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }
        return "spacebound: Spring AOT metadata: \(types) types for reflection (\(methods) methods and "
            + "\(fields) fields by name), \(resourcePatterns) resource patterns, \(proxies) proxies; "
            + (refused.isEmpty ? "nothing unsupported" : "not supported: " + refused.joined(separator: ", ")) + "\n"
    }
}
