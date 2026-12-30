import ClassFile
import Codegen
import Foundation
import BuildSupport

/// The file that `java.lang.Packages` reads: what the manifests of the jars
/// say about the packages of the program's classes.
func packageVersions(of classes: [String: ClassFile], catalog: LazyClassCatalog?) throws -> [String: [UInt8]] {
    guard classes["java/lang/Packages"] != nil, let catalog else { return [:] }
    let attributes = ["Specification", "Implementation"].flatMap { part in
        ["Title", "Version", "Vendor"].map { "\(part)-\($0)" }
    } + ["Sealed"]
    var packages = Set<String>()
    var text = ""
    // A package can be in more than one jar. The JVM goes by the first class
    // that it loads.
    for name in classes.keys.sorted() {
        guard let slash = name.lastIndex(of: "/"), case let package = String(name[..<slash]), !packages.contains(package),
            let manifest = try catalog.manifest(ofClass: name)
        else { continue }
        packages.insert(package)
        let values = attributes.map { manifest.attribute($0, ofPackage: package) }
        guard values.contains(where: { $0 != nil }) else { continue }
        text += package.replacingOccurrences(of: "/", with: ".") + "\n"
        text += values.map { ($0.map { "=" + $0 } ?? "") + "\n" }.joined()
    }
    return [packageVersionsFile: Array(text.utf8)]
}
