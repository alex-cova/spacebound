import BuildSupport
import ClassFile
import Foundation
import SpringSupport
import ZIPFoundation

/// `--spring-aot`: whether a program starts from what Spring's ahead-of-time
/// processing generated for it.
public enum SpringAotMode: String, Sendable {
    case auto, enabled, disabled
}

/// An input as the detector sees it. The classes of a Spring Boot jar are
/// below `BOOT-INF/classes/`.
func springAotInput(_ path: String) -> SpringAotInput {
    var isDirectory: ObjCBool = false
    _ = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
    if isDirectory.boolValue {
        return SpringAotInput(
            path: path, manifest: [:],
            contains: { FileManager.default.fileExists(atPath: "\(path)/\($0).class") },
            initializers: {
                let suffix = springAotInitializerSuffix + ".class"
                return (FileManager.default.enumerator(atPath: path)?.compactMap { $0 as? String } ?? [])
                    .filter { $0.hasSuffix(suffix) }.sorted().map { String($0.dropLast(6)) }
            })
    }
    let archive = path.hasSuffix(".jar") || path.hasSuffix(".zip")
        ? try? Archive(url: URL(fileURLWithPath: path), accessMode: .read) : nil
    let prefix = "BOOT-INF/classes/"
    return SpringAotInput(
        path: path, manifest: archive == nil ? [:] : mainAttributes(path),
        contains: { archive?["\(prefix)\($0).class"] != nil || archive?["\($0).class"] != nil },
        initializers: {
            let suffix = springAotInitializerSuffix + ".class"
            return (archive?.map(\.path) ?? []).filter { $0.hasSuffix(suffix) }.sorted().map {
                String(($0.hasPrefix(prefix) ? $0.dropFirst(prefix.count) : $0[...]).dropLast(6))
            }
        })
}

/// What the `spring.properties` of an input says about `spring.aot.enabled`.
/// Spring reads that file before the system properties.
func springPropertiesAot(_ inputs: [String]) -> Bool? {
    for input in inputs {
        let files = (try? ClassSource.resources(path: input, root: "", suffixes: ["spring.properties"])) ?? []
        for file in files where file.name == "spring.properties" && (file.root == "" || file.root == "/BOOT-INF/classes") {
            for line in String(decoding: file.data ?? Data(), as: UTF8.self).split(whereSeparator: \.isNewline) {
                let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if parts.count == 2, parts[0] == "spring.aot.enabled" { return parts[1].lowercased() == "true" }
            }
        }
    }
    return nil
}

/// Decides before anything is keyed on the request, whether the program starts
/// from Spring's generated code, and gives such a build what that needs.
func resolveSpringAot(_ request: inout BuildRequest, warn: (String) -> Void) throws {
    request.springAotApplication = nil
    guard request.springAot != .disabled else { return }
    let detected = detectSpringAot(request.inputs.map(springAotInput), mainClass: request.mainClass)
    let application: String
    switch detected {
    case .processed(let name):
        application = name.replacingOccurrences(of: "/", with: ".")
    case .incomplete(let expected):
        throw BuildError.io(
            "the manifest says that Spring processed the application ahead of time, but no input has "
                + "\(expected.replacingOccurrences(of: "/", with: ".")). Run the build's process-aot goal, "
                + "or pass --spring-aot=disabled")
    case .none:
        guard request.springAot == .enabled else { return }
        throw BuildError.io(
            "--spring-aot=enabled, but no input has the \(springAotInitializerSuffix) class of the application. "
                + "Run the build's process-aot goal and give its output as an input")
    }
    if springPropertiesAot(request.inputs) == false {
        let said = "spring.properties in the inputs sets spring.aot.enabled=false, which Spring reads first"
        if request.springAot == .enabled { throw BuildError.io("--spring-aot=enabled, but " + said) }
        warn("spacebound: warning: \(application) was processed ahead of time, but \(said)")
        return
    }
    request.springAotApplication = application
    var given: [String] = []
    if !request.reflectionGiven {
        request.reflection = .app
        given.append("--reflection=app")
    }
    if !request.missingClassesGiven {
        request.missingClasses = .runtime
        given.append("--missing-classes=runtime")
    }
    let with = given.isEmpty ? "" : ", building with " + given.joined(separator: " ")
    warn("spacebound: \(application) was processed by Spring ahead of time\(with) (--spring-aot=disabled to turn off)")
}

/// The suffixes of the classes that Spring's processing generates, by what they do.
private let generatedSuffixes = [
    "initializers": springAotInitializerSuffix, "bean_factory_registrations": "__BeanFactoryRegistrations",
    "bean_definitions": "__BeanDefinitions", "autowiring": "__Autowiring",
]

/// For `--stats-json`: what the build found of Spring's generated code, and the options it was built with.
func springAotReport(_ request: BuildRequest, classes: Set<String>) -> [String: Any] {
    var report: [String: Any] = ["mode": request.springAot.rawValue, "active": request.springAotApplication != nil]
    guard let application = request.springAotApplication else { return report }
    report["application"] = application
    report["initializer"] = application + springAotInitializerSuffix
    report["reflection"] = request.reflection.rawValue
    report["reflection_chosen_by"] = request.reflectionGiven ? "command line" : "detection"
    report["missing_classes"] = request.missingClasses == .runtime ? "runtime" : "error"
    report["missing_classes_chosen_by"] = request.missingClassesGiven ? "command line" : "detection"
    var generated: [String: [String]] = [:]
    for (kind, suffix) in generatedSuffixes {
        generated[kind] = classes.filter { $0.hasSuffix(suffix) }
            .map { $0.replacingOccurrences(of: "/", with: ".") }.sorted()
    }
    report["generated"] = generated
    report["bean_definition_classes"] = classes.count { $0.contains("__BeanDefinitions") }
    report["generated_proxy_classes"] = classes.count { $0.contains("$$SpringCGLIB$$") }
    return report
}
