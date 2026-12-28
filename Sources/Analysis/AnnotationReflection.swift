import ClassFile

/// The classes that annotations need when the program reads them.
public let typeAnnotationParser = "sun/reflect/annotation/TypeAnnotationParser"

enum AnnotationReflection {
    static func reads(owner: String, name: String) -> Bool {
        guard owner == "java/lang/Class" || owner.hasPrefix("java/lang/reflect/") else { return false }
        return [
            "getAnnotation", "getAnnotations", "getDeclaredAnnotation", "getDeclaredAnnotations",
            "isAnnotationPresent", "getParameterAnnotations", "getDefaultValue",
        ].contains(name)
    }

    struct Names {
        var types: Set<String> = []
        var enums: Set<String> = []
        var classes: Set<String> = []
        var strings: [String] = []

        fileprivate mutating func add(_ annotation: RuntimeAnnotation) {
            types.insert(annotation.type)
            // Reading what is said about an annotation type is rare, and
            // would keep enums of the JDK in every such program. The class
            // that holds repeated ones is what `getAnnotationsByType` reads.
            guard !annotation.type.hasPrefix("java/lang/annotation/") || annotation.type.hasSuffix("/Repeatable")
            else { return }
            for member in annotation.members { add(member.value) }
        }

        fileprivate mutating func add(_ value: AnnotationValue) {
            switch value {
            case .string(let text): strings.append(text)
            case .primitive: break
            case .className(let descriptor):
                let element = descriptor.drop { $0 == "[" }
                if element.hasPrefix("L") { classes.insert(String(element.dropFirst().dropLast())) }
            case .enumConst(let type, _): enums.insert(type)
            case .nested(let annotation): add(annotation)
            case .array(let values): for value in values { add(value) }
            }
        }
    }

    /// What the annotations in a class file and the default values of an
    /// annotation type name.
    static func names(in classFile: ClassFile, readsTypes: Bool) -> Names {
        var names = Names()
        let pool = classFile.pool
        let source = classFile.thisClass
        // A malformed attribute has no annotations at run time either.
        func add(_ attributes: [AttributeInfo]) {
            for annotation in (try? runtimeAnnotations(of: attributes, pool: pool, source: source)) ?? [] {
                names.add(annotation)
            }
            guard readsTypes else { return }
            for found in (try? runtimeTypeAnnotations(of: attributes, pool: pool, source: source)) ?? [] {
                names.add(found.annotation)
            }
        }
        add(classFile.attributes)
        for component in (try? classFile.recordComponents()) ?? [] { add(component.attributes) }
        for field in classFile.fields { add(field.attributes) }
        for method in classFile.methods {
            add(method.attributes)
            let parameters = (try? runtimeParameterAnnotations(of: method, in: classFile, source: source)) ?? []
            for annotation in parameters.joined() { names.add(annotation) }
            if let value = try? annotationDefault(of: method, pool: pool, source: source) { names.add(value) }
        }
        return names
    }
}
