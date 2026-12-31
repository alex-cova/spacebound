import ClassFile

/// The rules for frameworks that look members up by reflection: Spring,
/// Thymeleaf and Jackson. Reachability calls into this stateful rule set from
/// `noteClass` and from call sites; the state remembers which classes were
/// already rooted so the result does not depend on discovery order.
final class FrameworkRules {
    private let ensureLoaded: (String) -> Void
    private let noteClass: (String) -> Void
    private let noteCall: (MethodRef) -> Void
    private let noteMemberTypes: (String) -> Void
    private let insertNamedClass: (String) -> Void
    private let insertNamedPlatformInterface: (String) -> Void
    private let insertSetterClass: (String) -> Void
    private let recordReflectedExternalMethod: (String, String) -> Void
    private let classNamed: (String) -> ClassFile?
    private let isLoaded: (String) -> Bool
    private let orderedInterfaces: (String) -> [String]
    private let superclassChain: (String) -> [String]
    private let keepsNamedConstructors: Bool
    private let sameArchive: ((String, String) -> Bool)?

    private var springDataRepositoryTypes: [String: Bool] = [:]

    /// Drop what answers without looking at a class again.
    func forgetMemos() {
        springDataRepositoryTypes = [:]
    }
    private var repositoryMethodNames = Set<String>()
    private var repositoryImplementationClasses = Set<String>()
    private var rootedHandlerClasses = Set<String>()
    private var rootedConfigurationClasses = Set<String>()
    private var keptNamedMethods = Set<String>()
    private var keptPropertyTypes = Set<String>()
    private var keptConstructors = Set<String>()

    init(
        ensureLoaded: @escaping (String) -> Void,
        noteClass: @escaping (String) -> Void,
        noteCall: @escaping (MethodRef) -> Void,
        noteMemberTypes: @escaping (String) -> Void,
        insertNamedClass: @escaping (String) -> Void,
        insertNamedPlatformInterface: @escaping (String) -> Void,
        insertSetterClass: @escaping (String) -> Void,
        recordReflectedExternalMethod: @escaping (String, String) -> Void,
        classNamed: @escaping (String) -> ClassFile?,
        isLoaded: @escaping (String) -> Bool,
        orderedInterfaces: @escaping (String) -> [String],
        superclassChain: @escaping (String) -> [String],
        keepsNamedConstructors: Bool,
        sameArchive: ((String, String) -> Bool)?
    ) {
        self.ensureLoaded = ensureLoaded
        self.noteClass = noteClass
        self.noteCall = noteCall
        self.noteMemberTypes = noteMemberTypes
        self.insertNamedClass = insertNamedClass
        self.insertNamedPlatformInterface = insertNamedPlatformInterface
        self.insertSetterClass = insertSetterClass
        self.recordReflectedExternalMethod = recordReflectedExternalMethod
        self.classNamed = classNamed
        self.isLoaded = isLoaded
        self.orderedInterfaces = orderedInterfaces
        self.superclassChain = superclassChain
        self.keepsNamedConstructors = keepsNamedConstructors
        self.sameArchive = sameArchive
    }

    /// Keep the public methods that a framework calls through reflection or a
    /// method lookup on an object of this class.
    func keepReflectivePublicMethods(of name: String) {
        ensureLoaded(name)
        guard let file = classNamed(name), !isPlatformClassName(name) else { return }
        insertNamedClass(name)
        noteMemberTypes(name)
        for method in file.methods
        where method.name != "<init>" && method.name != "<clinit>"
            && method.accessFlags & 0x0001 != 0 && method.code != nil
        {
            noteCall(MethodRef(className: name, name: method.name, descriptor: method.descriptor))
        }
    }

    /// Thymeleaf's template expressions call expression objects such as
    /// `#fields` and `#temporals` through Spring EL by reflection. Its `#mvc`
    /// object also builds delegate classes by name and makes them with
    /// `Class.getDeclaredConstructor`.
    func keepThymeleafExpressionType(of name: String) {
        guard name.hasPrefix("org/thymeleaf/expression/")
            || thymeleafExpressionClasses.contains(name)
        else { return }
        guard let file = classNamed(name) else { return }
        keepReflectivePublicMethods(of: name)
        if name == "org/thymeleaf/spring6/expression/Mvc" {
            for member in file.memberClasses where member.hasPrefix(name + "$") {
                ensureLoaded(member)
                guard let memberFile = classNamed(member) else { continue }
                noteClass(member)
                noteMemberTypes(member)
                for method in memberFile.methods where method.name == "<init>" && method.code != nil {
                    noteCall(MethodRef(className: member, name: method.name, descriptor: method.descriptor))
                }
            }
        }
    }

    /// Jackson serializes actuator response types (endpoints, health, metrics,
    /// caches, mappings) by discovering their public accessors. The DTOs live
    /// in the framework's jars, so their methods are not otherwise reachable
    /// from bytecode.
    func keepJacksonAccessors(of name: String) {
        guard name.hasPrefix("org/springframework/boot/")
                && (name.contains("/actuate/") || name.contains("/health/")),
            let file = classNamed(name)
        else { return }
        insertNamedClass(name)
        noteMemberTypes(name)
        for method in file.methods
        where method.name != "<init>" && method.name != "<clinit>"
            && method.accessFlags & 0x0009 == 0x0001 && method.code != nil
            && method.descriptor.hasPrefix("()")
            && method.descriptor != "()V"
        {
            noteCall(MethodRef(className: name, name: method.name, descriptor: method.descriptor))
        }
    }

    /// Spring Data type graph membership, cached for the many calls scanned.
    func conformsToSpringDataRepository(_ name: String) -> Bool {
        if let known = springDataRepositoryTypes[name] { return known }
        var seen = Set<String>()
        var pending = [name]
        var found = false
        while let next = pending.popLast() {
            guard seen.insert(next).inserted else { continue }
            if next == "org/springframework/data/repository/Repository" {
                found = true
                break
            }
            if isPlatformClassName(next) { continue }
            if let known = springDataRepositoryTypes[next] {
                if known { found = true; break }
                continue
            }
            ensureLoaded(next)
            guard let file = classNamed(next) else { continue }
            pending += file.interfaces
            if let superName = file.superClass, !isPlatformClassName(superName) {
                pending.append(superName)
            }
        }
        springDataRepositoryTypes[name] = found
        return found
    }

    /// Spring Data invokes the public method of a generated repository proxy on
    /// its target fragment class (usually `SimpleJpaRepository`) through
    /// `Method.invoke`. A call through a repository interface names the method;
    /// keep the matching public implementation methods.
    func keepRepositoryMethods(named names: Set<String>, of name: String) {
        ensureLoaded(name)
        guard let file = classNamed(name), !isPlatformClassName(name) else { return }
        insertNamedClass(name)
        noteMemberTypes(name)
        for method in file.methods
        where method.name != "<init>" && method.name != "<clinit>"
            && method.accessFlags & 0x0001 != 0 && method.code != nil
            && names.contains(method.name)
        {
            noteCall(MethodRef(className: name, name: method.name, descriptor: method.descriptor))
        }
    }

    func keepRepositoryMethods(onImplementation name: String, named names: Set<String>) {
        var current: String? = name
        while let cls = current, !isPlatformClassName(cls) {
            keepRepositoryMethods(named: names, of: cls)
            current = classNamed(cls)?.superClass
        }
    }

    func noteSpringDataRepositoryCall(owner: String, name: String) {
        guard keepsNamedConstructors, !isPlatformClassName(owner),
            conformsToSpringDataRepository(owner)
        else { return }
        guard repositoryMethodNames.insert(name).inserted else { return }
        for implementation in repositoryImplementationClasses.sorted() {
            keepRepositoryMethods(onImplementation: implementation, named: [name])
        }
    }

    func keepSpringDataRepositoryMethods(of name: String) {
        guard keepsNamedConstructors, !isPlatformClassName(name),
            let file = classNamed(name), file.accessFlags & 0x0400 == 0,
            conformsToSpringDataRepository(name)
        else { return }
        repositoryImplementationClasses.insert(name)
        if !repositoryMethodNames.isEmpty {
            keepRepositoryMethods(onImplementation: name, named: repositoryMethodNames)
        }
    }

    /// A class that Spring MVC finds as a controller has handler methods
    /// called by reflection. Root them, inherited ones too.
    func rootHandlerMethods(of name: String) {
        guard rootedHandlerClasses.insert(name).inserted else { return }
        ensureLoaded(name)
        guard let file = classNamed(name), !isPlatformClassName(name) else { return }
        let classAnnotations = (try? runtimeAnnotations(
            of: file.attributes, pool: file.pool, source: name)) ?? []
        let isReflective = classAnnotations.contains {
            $0.type == "org/springframework/aot/hint/annotation/Reflective"
        }
        let isController = isReflective || classAnnotations.contains { annotation in
            [
                "org/springframework/stereotype/Controller",
                "org/springframework/web/bind/annotation/RestController",
                "org/springframework/web/bind/annotation/RequestMapping",
                "org/springframework/boot/actuate/endpoint/annotation/Endpoint",
            ].contains(annotation.type)
        }
        let handlerAnnotations: Set<String> = [
            "org/springframework/web/bind/annotation/RequestMapping",
            "org/springframework/web/bind/annotation/GetMapping",
            "org/springframework/web/bind/annotation/PostMapping",
            "org/springframework/web/bind/annotation/PutMapping",
            "org/springframework/web/bind/annotation/DeleteMapping",
            "org/springframework/web/bind/annotation/PatchMapping",
            "org/springframework/web/bind/annotation/ExceptionHandler",
            "org/springframework/web/bind/annotation/InitBinder",
            "org/springframework/web/bind/annotation/ModelAttribute",
            "org/springframework/aot/hint/annotation/Reflective",
            "org/springframework/web/bind/annotation/ResponseBody",
            "org/springframework/boot/actuate/endpoint/annotation/ReadOperation",
            "org/springframework/boot/actuate/endpoint/annotation/WriteOperation",
            "org/springframework/boot/actuate/endpoint/annotation/DeleteOperation",
            "org/springframework/boot/actuate/endpoint/annotation/Selector",
            "org/springframework/boot/actuate/endpoint/annotation/Endpoint",
        ]
        var classes: [(String, ClassFile)] = []
        var current: String? = name
        var seen = Set<String>()
        while let cls = current, seen.insert(cls).inserted, let owner = classNamed(cls) {
            classes.append((cls, owner))
            current = owner.superClass
        }
        for (cls, owner) in classes {
            for method in owner.methods where method.name != "<init>" && method.name != "<clinit>" {
                let annotations = (try? runtimeAnnotations(
                    of: method.attributes, pool: owner.pool, source: cls)) ?? []
                guard isController || annotations.contains(where: { handlerAnnotations.contains($0.type) }) else {
                    continue
                }
                insertNamedClass(cls)
                noteMemberTypes(cls)
                noteCall(MethodRef(className: cls, name: method.name, descriptor: method.descriptor))
            }
        }
    }

    /// Methods that a framework calls reflectively on a configuration class,
    /// including an inherited one.
    func rootConfigurationMethods(of name: String) {
        guard rootedConfigurationClasses.insert(name).inserted else { return }
        var classes: [(String, ClassFile)] = []
        var current: String? = name
        var seen = Set<String>()
        while let cls = current, seen.insert(cls).inserted, let file = classNamed(cls) {
            classes.append((cls, file))
            current = file.superClass
        }
        let entryAnnotations: Set<String> = [
            "org/springframework/context/annotation/Bean",
            "org/springframework/context/annotation/Lookup",
            "org/springframework/beans/factory/annotation/Autowired",
            "org/springframework/beans/factory/annotation/Value",
            "org/springframework/context/event/EventListener",
            "jakarta/annotation/PostConstruct",
            "jakarta/annotation/PreDestroy",
        ]
        var entries = Set<String>()
        for (cls, file) in classes {
            for method in file.methods where method.name != "<init>" && method.name != "<clinit>" {
                let annotations = (try? runtimeAnnotations(
                    of: method.attributes, pool: file.pool, source: cls)) ?? []
                if annotations.contains(where: { entryAnnotations.contains($0.type) }) {
                    entries.insert(method.name + method.descriptor)
                }
            }
        }
        for (cls, file) in classes {
            insertNamedClass(cls)
            noteMemberTypes(cls)
            for method in file.methods where method.name == "<init>" {
                noteCall(MethodRef(className: cls, name: method.name, descriptor: method.descriptor))
            }
            for method in file.methods where method.name != "<init>" && method.name != "<clinit>" {
                let annotations = (try? runtimeAnnotations(
                    of: method.attributes, pool: file.pool, source: cls)) ?? []
                guard annotations.contains(where: { entryAnnotations.contains($0.type) })
                    || entries.contains(method.name + method.descriptor)
                else { continue }
                noteCall(MethodRef(className: cls, name: method.name, descriptor: method.descriptor))
            }
            for member in file.memberClasses {
                ensureLoaded(member)
                guard isLoaded(member), !isPlatformClassName(member),
                    let memberFile = classNamed(member)
                else { continue }
                let annotations = (try? runtimeAnnotations(
                    of: memberFile.attributes, pool: memberFile.pool, source: member)) ?? []
                let configuration = annotations.contains { annotation in
                    [
                        "org/springframework/context/annotation/Configuration",
                        "org/springframework/boot/autoconfigure/AutoConfiguration",
                        "org/springframework/context/annotation/Import",
                        "org/springframework/context/annotation/ImportResource",
                        "org/springframework/stereotype/Component",
                    ].contains(annotation.type)
                }
                if configuration {
                    rootConfigurationMethods(of: member)
                }
            }
        }
    }

    /// A `Class.getMethod` or `Lookup.findStatic` call names a method and often a class nearby. Root
    /// the method on the non-platform classes that the same class names and
    /// that share its archive, as Hibernate's validation integrator does.
    func isReflectionGetMethod(_ target: MemberTarget) -> Bool {
        target.owner == "java/lang/Class"
            && ["getMethod", "getDeclaredMethod"].contains(target.name)
            && target.descriptor.hasPrefix("(Ljava/lang/String;")
            // A lookup has the class and the name as its first arguments.
            || target.owner == "java/lang/invoke/MethodHandles$Lookup"
                && ["findStatic", "findVirtual", "findSpecial"].contains(target.name)
    }

    func keepReflectionGetMethod(
        target: MemberTarget, insn: Instruction, code: CodeAttribute, classFile: ClassFile
    ) {
        guard isReflectionGetMethod(target),
            let position = code.instructions.firstIndex(where: { $0.offset == insn.offset })
        else { return }
        var methodName: String?
        var receiverClasses = Set<String>()
        var passedCall = false
        for earlier in code.instructions[..<position].suffix(32).reversed() {
            if passedCall { break }
            switch earlier.opcode {
            case .invokevirtual, .invokestatic, .invokespecial, .invokeinterface, .invokedynamic:
                if methodName != nil { passedCall = true }
                continue
            default:
                break
            }
            guard case .constantPool(let index) = earlier.operand,
                let entry = try? classFile.pool.entry(at: index, source: classFile.thisClass)
            else { continue }
            switch entry {
            case .class(let nameIndex):
                if methodName != nil,
                    let name = try? classFile.pool.utf8(at: nameIndex, source: classFile.thisClass),
                    !name.hasPrefix("[")
                {
                    receiverClasses.insert(name)
                }
            case .string(let textIndex):
                if methodName == nil,
                    let text = try? classFile.pool.utf8(at: textIndex, source: classFile.thisClass),
                    !text.isEmpty, !isQualifiedName(text), text.count < 160
                {
                    methodName = text
                }
            default:
                break
            }
        }
        guard let methodName else { return }
        var candidates = Set<String>()
        for index in 1 ..< max(1, classFile.pool.count) {
            guard let entry = try? classFile.pool.entry(at: index, source: classFile.thisClass) else { continue }
            let text: String?
            switch entry {
            case .class(let nameIndex):
                text = try? classFile.pool.utf8(at: nameIndex, source: classFile.thisClass)
            case .string(let textIndex):
                text = try? classFile.pool.utf8(at: textIndex, source: classFile.thisClass)
            default:
                text = nil
            }
            guard let text, text.count < 200, !text.hasPrefix("[") else { continue }
            let name = text.contains("/") ? text : text.replacingOccurrences(of: ".", with: "/")
            guard isQualifiedName(text) || text.contains("/") else { continue }
            candidates.insert(name)
        }
        for candidate in candidates.sorted() {
            let platform = isPlatformClassName(candidate)
            if !platform, let sameArchive, !sameArchive(classFile.thisClass, candidate) { continue }
            ensureLoaded(candidate)
            guard isLoaded(candidate) else {
                if receiverClasses.contains(candidate) {
                    recordReflectedExternalMethod(candidate, methodName)
                }
                continue
            }
            keepNamedMethod(on: candidate, named: methodName)
        }
    }

    /// Spring definitions can name a factory method by text and class literal.
    /// Keep that method on the class and its ancestors.
    func keepNamedMethod(on className: String, named methodName: String) {
        ensureLoaded(className)
        guard isLoaded(className),
            keptNamedMethods.insert(className + "\0" + methodName).inserted
        else { return }
        insertNamedClass(className)
        let chain = [className] + Array(superclassChain(className).dropFirst())
            + orderedInterfaces(className)
        for owner in chain {
            guard let file = classNamed(owner) else { continue }
            noteMemberTypes(owner)
            for method in file.methods where method.name == methodName {
                insertNamedClass(owner)
                noteCall(MethodRef(className: owner, name: method.name, descriptor: method.descriptor))
            }
        }
    }

    /// Spring's bean definition builders name a class and factory method by
    /// text. Keep that method too.
    func isBeanDefinitionFactory(_ target: MemberTarget) -> Bool {
        (target.owner.hasSuffix("BeanDefinitionBuilder") || target.owner.hasSuffix("RootBeanDefinition"))
            && (["rootBeanDefinition", "genericBeanDefinition", "<init>"].contains(target.name)
                || target.owner.hasSuffix("BeanDefinitionBuilder") && target.name == "setFactoryMethod")
            && target.descriptor.contains("Ljava/lang/String;")
    }

    func keepSpringBeanDefinitionFactory(
        target: MemberTarget, insn: Instruction, code: CodeAttribute, classFile: ClassFile
    ) {
        guard isBeanDefinitionFactory(target) else { return }
        var namedClass: String?
        var namedMethod: String?
        let position = code.instructions.firstIndex(where: { $0.offset == insn.offset }) ?? 0
        let previous = code.instructions[..<position].suffix(48).reversed()
        var sawMethodString = false
        for earlier in previous {
            guard case .constantPool(let poolIndex) = earlier.operand,
                let entry = try? classFile.pool.entry(at: poolIndex, source: classFile.thisClass)
            else { continue }
            switch entry {
            case .class(let nameIndex) where namedClass == nil:
                if let text = try? classFile.pool.utf8(at: nameIndex, source: classFile.thisClass) {
                    namedClass = text
                }
            case .string(let textIndex):
                guard let text = try? classFile.pool.utf8(at: textIndex, source: classFile.thisClass),
                    !text.isEmpty, text.count < 160
                else { continue }
                if target.name == "setFactoryMethod" {
                    if !sawMethodString {
                        namedMethod = text
                        sawMethodString = true
                    } else if namedClass == nil, isQualifiedName(text) {
                        let candidate = text.replacingOccurrences(of: ".", with: "/")
                        ensureLoaded(candidate)
                        if isLoaded(candidate) { namedClass = candidate }
                    }
                } else if namedMethod == nil, !isQualifiedName(text) {
                    namedMethod = text
                }
            default: break
            }
        }
        if let namedClass, let namedMethod {
            keepNamedMethod(on: namedClass, named: namedMethod)
        }
    }

    /// Configuration-property classes and their nested property types, whose
    /// constructors and accessors Spring's binder finds by reflection.
    func keepPropertyType(of name: String, topLevel: String, isTop: Bool = false) {
        ensureLoaded(name)
        guard let file = classNamed(name), !isPlatformClassName(name),
            keptPropertyTypes.insert(name).inserted
        else { return }
        noteClass(name)
        insertNamedClass(name)
        noteMemberTypes(name)
        for method in file.methods where method.name == "<init>" || (
            method.accessFlags & 0x0009 == 0x0001 && method.code != nil)
        {
            noteCall(MethodRef(className: name, name: method.name, descriptor: method.descriptor))
        }
        var nested = Set<String>()
        for field in file.fields { nested.formUnion(descriptorClassNames(field.descriptor)) }
        nested.formUnion(file.classesInSignatures(ofMembers: true))
        let prefix = topLevel + "$"
        for type in nested.sorted() where type != name && type.hasPrefix(prefix) {
            keepPropertyType(of: type, topLevel: topLevel)
        }
    }

    func isConfigurationProperties(_ file: ClassFile) -> Bool {
        let annotations = (try? runtimeAnnotations(
            of: file.attributes, pool: file.pool, source: file.thisClass)) ?? []
        return annotations.contains { $0.type == "org/springframework/boot/context/properties/ConfigurationProperties" }
    }

    /// A framework makes objects of the classes it names.
    func keepConstructors(of name: String) {
        guard keepsNamedConstructors else { return }
        if isPlatformClassName(name) {
            insertNamedPlatformInterface(name)
            return
        }
        ensureLoaded(name)
        guard let classFile = classNamed(name), !keptConstructors.contains(name) else { return }
        noteMemberTypes(name)
        // The handler of a proxy calls the methods of an interface by
        // reflection. The calls that reach the proxy keep their code.
        if classFile.accessFlags & 0x2200 == 0x0200 {
            keptConstructors.insert(name)
            insertNamedClass(name)
            for parent in classFile.interfaces { keepConstructors(of: parent) }
            return
        }
        guard classFile.accessFlags & 0x0600 == 0 else { return }
        keptConstructors.insert(name)
        insertNamedClass(name)
        for method in classFile.methods where method.name == "<init>" {
            noteCall(MethodRef(className: name, name: method.name, descriptor: method.descriptor))
        }
        rootConfigurationMethods(of: name)
        keepSetters(of: classFile)
        if isConfigurationProperties(classFile) {
            keepPropertyType(of: name, topLevel: name)
        }
    }

    /// It also sets the properties of those objects, by the names of the
    /// public setters, inherited ones included.
    func keepSetters(of classFile: ClassFile) {
        var next: ClassFile? = classFile
        while let current = next, !isPlatformClassName(current.thisClass) {
            for method in current.methods
            where method.accessFlags & 0x0009 == 0x0001 && method.name.hasPrefix("set") && method.name.count > 3 {
                guard let parsed = try? parseMethodDescriptor(method.descriptor), parsed.parameters.count == 1
                else { continue }
                insertSetterClass(current.thisClass)
                noteCall(MethodRef(
                    className: current.thisClass, name: method.name, descriptor: method.descriptor))
            }
            guard let parent = current.superClass else { return }
            ensureLoaded(parent)
            next = classNamed(parent)
        }
    }
}

/// Thymeleaf builds these expression objects and delegates from template
/// expression names, and Spring EL invokes their public methods by reflection.
private let thymeleafExpressionClasses: Set<String> = [
    "org/thymeleaf/spring6/expression/Fields",
    "org/thymeleaf/spring6/expression/Mvc",
    "org/thymeleaf/spring6/expression/RequestDataValues",
    "org/thymeleaf/spring6/expression/Themes",
]

/// The classes in a descriptor, including arrays and member classes. Shared
/// with the Spring configuration-property collector.
func descriptorClassNames(_ descriptor: String) -> [String] {
    descriptor.split(separator: ";").compactMap { part in
        part.firstIndex(of: "L").map { String(part[part.index(after: $0)...]) }
    }
}
