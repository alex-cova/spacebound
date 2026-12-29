import Analysis
import ClassFile
import Codegen
import BuildSupport

/// What a program knows of a class of the JDK that only the members of other
/// classes name, as the type of a parameter or what a method returns.
/// Reflection can give the `Class` object for it, which has no members.
struct ClassOutline {
    var name: String
    var superclass: String?
    var interfaces: [String]
    var enclosing: String?
    var modifiers: Int
    var isAnnotated: Bool
}

/// The outlines of the classes that `classes` name and the program, which has
/// those in `included`, does not have.
func outlines(of included: Set<String>, classes: [ClassFile], catalog: OnDemandJDKCatalog) throws -> [ClassOutline] {
    var pending = Set<String>()
    func note(_ descriptor: String) {
        for part in descriptor.split(separator: ";") {
            guard let start = part.firstIndex(of: "L") else { continue }
            let name = String(part[part.index(after: start)...])
            if isPlatformClassName(name), !included.contains(name) { pending.insert(name) }
        }
    }
    for file in classes {
        for method in file.reflectedMethods { note(method.descriptor) }
        for field in file.fields { note(field.descriptor) }
        for method in file.methods {
            for name in reflectExceptionNames(method: method, classFile: file) { note("L\(name);") }
        }
    }
    var result: [String: ClassOutline] = [:]
    while let name = pending.popFirst() {
        guard result[name] == nil, let file = try catalog.outline(of: name) else { continue }
        result[name] = ClassOutline(
            name: name, superclass: file.accessFlags & 0x0200 != 0 ? nil : file.superClass, interfaces: file.interfaces,
            enclosing: file.nesting?.enclosingClass, modifiers: Int((file.nesting?.accessFlags ?? file.accessFlags) & 0xFFDF),
            isAnnotated: file.attributes.contains { $0.name == "RuntimeVisibleAnnotations" })
        for name in file.interfaces + [file.superClass].compactMap({ $0 }) { note("L\(name);") }
    }
    return result.values.sorted { $0.name < $1.name }
}
