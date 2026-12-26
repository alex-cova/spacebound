import Analysis
import ClassFile
import Codegen
import Foundation

/// The names in the expressions of a program: those of its classes, and those
/// in the files that Spring reads values and beans from.
func expressionNames(inputs: [String], classes: [ClassFile], catalog: LazyClassCatalog?) -> ExpressionNames {
    var names = ExpressionNames()
    for classFile in classes where !isPlatformClassName(classFile.thisClass) { names.add(classFile) }
    let suffixes = [".properties", ".yml", ".yaml", ".xml"]
    for input in inputs {
        // Their classes were read before, so the files can be too.
        let resources = try? (catalog?.resources(path: input, root: "", suffixes: suffixes)
            ?? ClassSource.resources(path: input, root: "", suffixes: suffixes))
        for resource in resources ?? [] {
            guard let data = resource.data, data.range(of: Data("#{".utf8)) != nil else { continue }
            names.add(template: String(decoding: data, as: UTF8.self))
        }
    }
    return names
}

/// Classes that the runtime provides and whose objects expressions can have. A
/// program with its own version of one compiles that instead.
private let runtimeValueClasses =
    [
        "Object", "String", "StringBuilder", "StringBuffer", "CharSequence", "Comparable", "Iterable", "Boolean", "Byte",
        "Character", "Short", "Integer", "Long", "Float", "Double", "Number", "Enum", "Class", "Throwable", "Thread",
        "Runtime",
    ].map { "java/lang/" + $0 }
    + [
        "Locale", "Optional", "List", "Set", "Map", "Collection", "Iterator", "regex/Pattern", "regex/Matcher",
        "stream/Stream", "stream/IntStream", "concurrent/TimeUnit", "concurrent/atomic/AtomicBoolean",
        "concurrent/atomic/AtomicInteger", "concurrent/atomic/AtomicLong", "concurrent/atomic/AtomicReference",
    ].map { "java/util/" + $0 } + ["java/time/temporal/ChronoUnit", "java/nio/file/Path"]

/// Classes that call the methods of the JDK that expressions name and the
/// runtime implements. See `CallClass`.
func callClasses(
    for names: ExpressionNames, classes: [String: ClassFile], catalog: OnDemandJDKCatalog
) throws -> [ClassFile] {
    var result: [ClassFile] = []
    // Their methods are called on objects of many classes, so more of them work.
    let supertypes = try ["Number", "CharSequence", "Comparable", "Object"].compactMap {
        try catalog.declaration(of: "java/lang/" + $0)
    }
    func add(_ target: ClassFile, isLoaded: Bool) throws {
        func isCalled(_ method: MethodInfo) -> Bool {
            guard method.accessFlags & 0x0001 != 0 else { return false }
            if method.name == "<init>" {
                return !isLoaded && target.accessFlags & 0x0400 == 0 && names.types.contains(target.thisClass)
            }
            return names.methods.contains(method.name)
                && (!isLoaded || isIntrinsic(
                    owner: target.thisClass, name: method.name, descriptor: method.descriptor,
                    isStatic: method.accessFlags & 0x0008 != 0, isLoaded: true))
        }
        // The compiler of the JDK adds methods with other return types.
        let written = Set(target.methods.filter { $0.accessFlags & 0x1000 == 0 }.map(signature))
        let methods = target.methods.filter {
            isCalled($0) && ($0.accessFlags & 0x1000 == 0 || !written.contains(signature($0)))
        }
        let fields = isLoaded
            ? []
            : target.fields.filter { $0.accessFlags & 0x0009 == 0x0009 && names.fields.contains($0.name) }
        guard !methods.isEmpty || !fields.isEmpty else { return }
        result.append(try CallClass.make(calling: methods, reading: fields, of: target) { method in
            guard !isLoaded, method.accessFlags & 0x0008 == 0,
                !isIntrinsic(
                    owner: target.thisClass, name: method.name, descriptor: method.descriptor, isStatic: false)
            else { return nil }
            // `Comparable` has it with a type parameter.
            let descriptor = method.name == "compareTo" ? "(Ljava/lang/Object;)I" : method.descriptor
            let owner = supertypes.first { supertype in
                ([target.superClass, "java/lang/Object"] + target.interfaces).contains(supertype.thisClass)
                    && supertype.methods.contains { $0.name == method.name && $0.descriptor == descriptor }
            }
            return owner.map { ($0, descriptor) }
        })
    }
    for name in classes.keys.sorted() where name.hasPrefix("java/") {
        guard let file = classes[name], (file.nesting?.accessFlags ?? file.accessFlags) & 0x0001 != 0 else { continue }
        try add(file, isLoaded: true)
    }
    for name in Set(runtimeValueClasses).union(names.types).sorted()
    where classes[name] == nil && name.hasPrefix("java/") {
        if let file = try catalog.declaration(of: name) { try add(file, isLoaded: false) }
    }
    return result
}

/// The name and parameters of a method.
private func signature(_ method: MethodInfo) -> String {
    method.name + method.descriptor.prefix { $0 != ")" }
}
