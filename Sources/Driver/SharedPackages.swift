import ClassFile
import Foundation

/// A package that a module of the JDK exports or opens to the program, beyond
/// what the module itself says.
public struct SharedPackage: Hashable, Sendable {
    public let module: String
    /// With slashes, as in `java/lang`.
    public let package: String
    /// Whether private members of its classes can be opened by reflection.
    public let isOpen: Bool

    /// The value of `--add-opens` or `--add-exports`, such as
    /// `java.base/java.lang=ALL-UNNAMED`. The program is the unnamed module,
    /// so other targets have no effect here, and the target can be left out.
    public init?(_ text: String, isOpen: Bool) {
        let sides = text.split(separator: "=", omittingEmptySubsequences: false)
        let names = sides[0].split(separator: "/", omittingEmptySubsequences: false)
        guard sides.count <= 2, names.count == 2, !names[0].isEmpty, !names[1].isEmpty, sides.last?.isEmpty == false else {
            return nil
        }
        if sides.count == 2, !sides[1].split(separator: ",").contains("ALL-UNNAMED") { return nil }
        module = String(names[0])
        package = names[1].replacingOccurrences(of: ".", with: "/")
        self.isOpen = isOpen
    }

    /// The packages that the manifest of the program's jar asks for, as with
    /// `java -jar`.
    static func inManifest(_ attributes: [String: String]) -> [SharedPackage] {
        [("Add-Exports", false), ("Add-Opens", true)].flatMap { key, isOpen in
            (attributes[key] ?? "").split(separator: " ").compactMap { SharedPackage(String($0), isOpen: isOpen) }
        }
    }

    /// Those of the options of a build and of the first jar with a main class.
    static func all(of request: BuildRequest) -> [SharedPackage] {
        let jars = request.inputs.lazy.filter { $0.hasSuffix(".jar") || $0.hasSuffix(".zip") }.map(mainAttributes)
        return request.sharedPackages + inManifest(jars.first { $0["Main-Class"] != nil } ?? [:])
    }
}
