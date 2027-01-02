import ClassFile
import Foundation

/// The reflection modes that are outside what is supported: the command line asks for
/// `--experimental-reflection` before it takes one.
extension ReflectionMode {
    public var isExperimental: Bool { self == .inferred || self == .full }

    /// What every build with an experimental mode says, with what the mode is known to get wrong.
    public var experimentalWarning: String? {
        let wrong: String
        switch self {
        case .minimal, .app: return nil
        case .inferred:
            wrong = "annotations of a class that nothing else reflects on can be missing without an error, Jackson "
                + "mapping of a class given as `X.class` can fail while running, and computed class names of "
                + "dependencies throw ClassNotFoundException"
        case .full:
            wrong = "a class of a jar that nothing names is not in the program, so the build fails if there is one"
        }
        return "spacebound: warning: --reflection=\(rawValue) is experimental and can answer other than the JVM: "
            + "\(wrong). --reflection=app is the supported mode\n"
    }
}

/// `--reflection=full` promises every class of the inputs, but only the classes of jars that the program
/// reaches are read. A lookup of another one would say that there is no such class.
func requireAllClasses(indexed: [String], loaded: (String) -> Bool) throws {
    let left = indexed.filter {
        !loaded($0) && $0 != "module-info" && !$0.hasSuffix("/module-info") && !$0.hasSuffix("package-info")
    }.sorted()
    guard !left.isEmpty else { return }
    let shown = left.prefix(5).map { $0.replacingOccurrences(of: "/", with: ".") }.joined(separator: ", ")
    let more = left.count > 5 ? " and \(left.count - 5) more" : ""
    throw BuildError.io(
        "--reflection=full would leave out \(left.count) classes of the jar inputs that nothing names "
            + "(\(shown)\(more)), and Class.forName would not find them. Give the classes as directories, "
            + "or use --reflection=app and name them in reachability metadata (--reflection-config)")
}

/// The classes of the application whose annotations `--reflection=inferred` drops.
func droppedAnnotationsWarning(_ classes: [ClassFile]) -> String? {
    func annotated(_ file: ClassFile, _ attributes: [AttributeInfo]) -> Bool {
        (try? runtimeAnnotations(of: attributes, pool: file.pool, source: file.thisClass))?.isEmpty == false
    }
    let names = classes.filter { file in
        annotated(file, file.attributes) || file.fields.contains { annotated(file, $0.attributes) }
            || file.methods.contains { annotated(file, $0.attributes) }
    }.map { $0.thisClass.replacingOccurrences(of: "/", with: ".") }.sorted()
    guard !names.isEmpty else { return nil }
    let more = names.count > 5 ? " and \(names.count - 5) more" : ""
    return "spacebound: warning: --reflection=inferred keeps no annotations of \(names.count) annotated classes "
        + "of the application, and asking for them answers null: \(names.prefix(5).joined(separator: ", "))\(more)\n"
}
