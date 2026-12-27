/// The JDK's own classes read the generic signatures that reflection gives.
/// The runtime calls these methods of them, in the order of
/// `spacebound_generics_t`.
public enum GenericReflection {
    public static let repository = "sun/reflect/generics/repository/ClassRepository"

    public static let methods: [MethodRef] = {
        let package = "sun/reflect/generics"
        let factory = "L\(package)/factory/GenericsFactory;"
        let type = "Ljava/lang/reflect/Type;"
        func scope(_ name: String, _ declaration: String) -> MethodRef {
            let owner = "\(package)/scope/\(name)"
            return MethodRef(className: owner, name: "make", descriptor: "(L\(declaration);)L\(owner);")
        }
        func info(_ name: String) -> MethodRef {
            let owner = "\(package)/repository/\(name)"
            return MethodRef(className: owner, name: "make", descriptor: "(Ljava/lang/String;\(factory))L\(owner);")
        }
        func part(_ owner: String, _ name: String, _ result: String) -> MethodRef {
            MethodRef(className: "\(package)/repository/\(owner)", name: name, descriptor: "()\(result)")
        }
        return [
            scope("ClassScope", "java/lang/Class"),
            scope("MethodScope", "java/lang/reflect/Method"),
            scope("ConstructorScope", "java/lang/reflect/Constructor"),
            MethodRef(
                className: "\(package)/factory/CoreReflectionFactory", name: "make",
                descriptor: "(Ljava/lang/reflect/GenericDeclaration;L\(package)/scope/Scope;)"
                    + "L\(package)/factory/CoreReflectionFactory;"),
            info("ClassRepository"), info("MethodRepository"), info("ConstructorRepository"), info("FieldRepository"),
            part("GenericDeclRepository", "getTypeParameters", "[Ljava/lang/reflect/TypeVariable;"),
            part("ClassRepository", "getSuperclass", type),
            part("ClassRepository", "getSuperInterfaces", "[\(type)"),
            part("MethodRepository", "getReturnType", type),
            part("ConstructorRepository", "getParameterTypes", "[\(type)"),
            part("ConstructorRepository", "getExceptionTypes", "[\(type)"),
            part("FieldRepository", "getGenericType", type),
        ]
    }()

    /// Whether the call gives types or type parameters with their arguments.
    static func reads(owner: String, name: String) -> Bool {
        guard owner == "java/lang/Class" || owner.hasPrefix("java/lang/reflect/") else { return false }
        return [
            "getTypeParameters", "getGenericSuperclass", "getGenericInterfaces", "getGenericType",
            "getGenericReturnType", "getGenericParameterTypes", "getGenericExceptionTypes", "getParameterizedType",
            "getAnnotatedSuperclass", "getAnnotatedInterfaces",
        ].contains(name)
    }
}
