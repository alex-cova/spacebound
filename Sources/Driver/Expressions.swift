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

/// Classes that call the methods of the JDK that the runtime implements, and
/// that expressions name or the program finds by name. See `CallClass`.
func callClasses(
    for names: ExpressionNames, found: [String: Set<String>], classes: [String: ClassFile], catalog: OnDemandJDKCatalog
) throws -> [ClassFile] {
    var result: [ClassFile] = []
    // Their methods are called on objects of many classes, so more of them work.
    let supertypes = try ["Number", "CharSequence", "Comparable", "Object"].compactMap {
        try catalog.declaration(of: "java/lang/" + $0)
    }
    func add(_ target: ClassFile, isLoaded: Bool) throws {
        let foundNames = found[target.thisClass] ?? []
        func isCalled(_ method: MethodInfo) -> Bool {
            if foundNames.contains(method.name) {
                let isStatic = method.accessFlags & 0x0008 != 0
                // The runtime does not have the private parts of what it replaces.
                if isLoaded, method.accessFlags & 0x0002 != 0,
                    !isReplacedMethod(owner: target.thisClass, name: method.name)
                { return false }
                return !isLoaded
                    || isIntrinsic(
                        owner: target.thisClass, name: method.name, descriptor: method.descriptor, isStatic: isStatic,
                        isLoaded: true)
                    || isHookedJDKBody(owner: target.thisClass, name: method.name, descriptor: method.descriptor)
            }
            guard target.thisClass.hasPrefix("java/"), method.accessFlags & 0x0001 != 0 else { return false }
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
    for name in classes.keys.sorted() where name.hasPrefix("java/") || found[name] != nil {
        guard let file = classes[name],
            found[name] != nil || (file.nesting?.accessFlags ?? file.accessFlags) & 0x0001 != 0
        else { continue }
        try add(file, isLoaded: true)
    }
    for name in Set(names.isEmpty ? [] : runtimeValueClasses).union(names.types).union(found.keys).sorted()
    where classes[name] == nil && name.hasPrefix("java/") {
        if let file = try catalog.declaration(of: name) { try add(file, isLoaded: false) }
    }
    return result
}

/// Call classes for runtime-owned JDK classes that code names, so reflection
/// can discover and invoke the methods the runtime implements for them.
func runtimeReflectionCallClasses(
    for names: Set<String>, reflectedMethods: [String: Set<String>], catalog: OnDemandJDKCatalog,
    existingClasses: [String: ClassFile]
) throws -> [ClassFile] {
    var result: [ClassFile] = []
    var declarations: [String: ClassFile] = [:]
    func adds(_ added: MethodRef) -> Bool {
        let cls: ClassFile?
        if let known = declarations[added.className] {
            cls = known
        } else if let loaded = try? catalog.load(binary: added.className) {
            declarations[added.className] = loaded
            cls = loaded
        } else {
            cls = nil
        }
        return cls?.methods.contains { $0.name == added.name && $0.descriptor == added.descriptor } == true
    }
    for name in names.sorted() where runtimeJDKClasses.contains(String(name.prefix { $0 != "$" })) {
        let callName = CallClass.prefix + name
        guard let file = try? catalog.declaration(of: name) else { continue }
        let present = existingClasses[callName].map { calls in
            Set(calls.methods.map { $0.name + "\t" + $0.descriptor })
        } ?? []
        let needed = reflectedMethods[name] ?? []
        let methods = file.methods.filter { method in
            let isStatic = method.accessFlags & 0x0008 != 0
            let caller = CallClass.method(calling: method, of: name)
            if present.contains(caller.name + "\t" + caller.descriptor) { return true }
            guard needed.contains(method.name), method.accessFlags & 0x0001 != 0,
                method.name != "<init>", betaSubsetInvokeRejection(owner: name, name: method.name) == nil
            else { return false }
            if isIntrinsic(
                owner: name, name: method.name, descriptor: method.descriptor, isStatic: isStatic, isLoaded: false)
            {
                return true
            }
            guard let added = addedMethod(
                caller: callName, owner: name, name: method.name, descriptor: method.descriptor, isStatic: isStatic)
            else { return false }
            return adds(added)
        }
        guard !methods.isEmpty else { continue }
        result.append(try CallClass.make(calling: methods, reading: [], of: file))
    }
    return result
}

/// Whether nothing implements this method of a class of the JDK: the runtime
/// has the class in C, and neither this method nor one in Java for it.
func isMissingInRuntime(_ method: MethodRef, isStatic: Bool, catalog: OnDemandJDKCatalog) throws -> Bool {
    let (owner, name, descriptor) = (method.className, method.name, method.descriptor)
    if owner == "java/lang/Thread", ["stop", "suspend", "resume"].contains(name) { return true }
    if try catalog.load(binary: owner) != nil { return false }
    if isIntrinsic(owner: owner, name: name, descriptor: descriptor, isStatic: isStatic) { return false }
    guard let added = addedMethod(caller: "", owner: owner, name: name, descriptor: descriptor, isStatic: isStatic) else {
        return true
    }
    return try catalog.load(binary: added.className)?.methods.contains {
        $0.name == added.name && $0.descriptor == added.descriptor
    } != true
}

/// The name and parameters of a method.
private func signature(_ method: MethodInfo) -> String {
    method.name + method.descriptor.prefix { $0 != ")" }
}
