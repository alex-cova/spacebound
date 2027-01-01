/// What the detector asks of an input.
public struct SpringAotInput {
    public var path: String
    /// The main section of the manifest, empty for a directory.
    public var manifest: [String: String]
    /// Whether the input itself, not a library nested in it, has this class.
    public var contains: (String) -> Bool
    /// The classes of the input itself that end in the initializer's suffix.
    public var initializers: () -> [String]

    public init(
        path: String, manifest: [String: String], contains: @escaping (String) -> Bool,
        initializers: @escaping () -> [String]
    ) {
        self.path = path
        self.manifest = manifest
        self.contains = contains
        self.initializers = initializers
    }
}

public enum SpringAotDetection: Equatable {
    /// The class whose generated initializer the input holds, with slashes.
    case processed(application: String)
    /// A manifest that says the program was processed, without the initializer.
    case incomplete(expected: String)
    case none
}

/// The name that Spring gives the class that starts an application context.
public let springAotInitializerSuffix = "__ApplicationContextInitializer"

/// Looks for the initializer of the entry class in the input that holds it:
/// `--main-class`, or else what a manifest names. Without either, one
/// initializer among the inputs, beside its class, tells the entry.
public func detectSpringAot(_ inputs: [SpringAotInput], mainClass: String?) -> SpringAotDetection {
    func slashed(_ name: String) -> String { name.replacingOccurrences(of: ".", with: "/") }
    var entries: [(name: String, input: SpringAotInput)] = []
    for input in inputs {
        if let mainClass {
            if input.contains(slashed(mainClass)) { entries.append((slashed(mainClass), input)) }
        } else if let named = input.manifest["Start-Class"] ?? input.manifest["Main-Class"] {
            entries.append((slashed(named), input))
        }
    }
    for entry in entries where entry.input.contains(entry.name + springAotInitializerSuffix) {
        return .processed(application: entry.name)
    }
    if entries.isEmpty, mainClass == nil {
        let found = inputs.flatMap { input in
            input.initializers().map { (String($0.dropLast(springAotInitializerSuffix.count)), input) }
        }.filter { $0.1.contains($0.0) }
        if found.count == 1 { return .processed(application: found[0].0) }
    }
    if let input = inputs.first(where: { $0.manifest["Spring-Boot-Native-Processed"] == "true" }) {
        let name = mainClass ?? input.manifest["Start-Class"] ?? input.manifest["Main-Class"] ?? "the entry class"
        return .incomplete(expected: slashed(name) + springAotInitializerSuffix)
    }
    return .none
}
