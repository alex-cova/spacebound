/// Runtime classes of `java.lang.reflect` that a program names but does not
/// make objects of.
let reflectionClasses = [
    "AccessibleObject", "AnnotatedType", "Executable", "InvocationTargetException", "Parameter", "RecordComponent",
]

let invocationTargetException = "java/lang/reflect/InvocationTargetException"

/// Methods of `java.lang.reflect` objects that are one runtime call.
/// `Method`, `Constructor`, `Field` and `Parameter` are runtime classes;
/// `Executable` is the type Spring and the JDK hold the first two by.
func reflectionFunction(owner: String, name: String, descriptor: String) -> String? {
    let member: Bool
    switch owner {
    case invocationTargetException:
        return name == "getTargetException" ? "spacebound_exception_get_cause" : nil
    case "java/lang/Class":
        switch (name, descriptor) {
        case ("isSealed", "()Z"): return "spacebound_class_is_sealed"
        case ("isRecord", "()Z"): return "spacebound_class_is_record"
        case ("getNestHost", "()Ljava/lang/Class;"): return "spacebound_class_nest_host"
        case ("getNestMembers", "()[Ljava/lang/Class;"): return "spacebound_class_nest_members"
        case ("getAnnotatedSuperclass", "()Ljava/lang/reflect/AnnotatedType;"):
            return "spacebound_class_annotated_superclass"
        case ("getAnnotatedInterfaces", "()[Ljava/lang/reflect/AnnotatedType;"):
            return "spacebound_class_annotated_interfaces"
        case ("isNestmateOf", "(Ljava/lang/Class;)Z"): return "spacebound_class_are_nest_mates"
        case ("getRecordComponents", "()[Ljava/lang/reflect/RecordComponent;"):
            return "spacebound_class_record_components"
        default: return nil
        }
    case "java/lang/reflect/AccessibleObject":
        switch (name, descriptor) {
        case ("equals", "(Ljava/lang/Object;)Z"): return "spacebound_member_equals"
        case ("hashCode", "()I"): return "spacebound_member_hash"
        case ("toString", "()Ljava/lang/String;"): return "spacebound_member_to_string"
        default:
            return name.contains("Annotation") ? reflectionSupertypeFunction(name: name, descriptor: descriptor) : nil
        }
    case "java/lang/reflect/AnnotatedType":
        if (name, descriptor) == ("getType", "()Ljava/lang/reflect/Type;") { return "spacebound_annotated_type" }
        member = false
    case "java/lang/reflect/RecordComponent":
        return recordComponentFunction(name: name, descriptor: descriptor)
    case "java/lang/reflect/Executable": member = true
    case "java/lang/reflect/Parameter":
        if let function = parameterFunction(name: name, descriptor: descriptor) { return function }
        member = false
    case "java/lang/reflect/Method", "java/lang/reflect/Constructor", "java/lang/reflect/Field": member = false
    default: return nil
    }
    switch (name, descriptor) {
    case ("equals", "(Ljava/lang/Object;)Z"): return "spacebound_member_equals"
    case ("hashCode", "()I"): return "spacebound_member_hash"
    case ("toString", "()Ljava/lang/String;"): return "spacebound_member_to_string"
    case ("getParameterTypes", "()[Ljava/lang/Class;"): return "spacebound_executable_parameter_types"
    case ("getParameterCount", "()I"): return "spacebound_executable_parameter_count"
    case ("getExceptionTypes", "()[Ljava/lang/Class;"): return "spacebound_executable_exception_types"
    case ("isVarArgs", "()Z"): return "spacebound_executable_is_varargs"
    case ("getParameters", "()[Ljava/lang/reflect/Parameter;"): return "spacebound_executable_parameters"
    case ("getGenericParameterTypes", "()[Ljava/lang/reflect/Type;"):
        return "spacebound_executable_generic_parameter_types"
    case ("getGenericExceptionTypes", "()[Ljava/lang/reflect/Type;"):
        return "spacebound_executable_generic_exception_types"
    case ("getGenericReturnType", "()Ljava/lang/reflect/Type;"):
        return "spacebound_method_generic_return_type"
    case ("getDefaultValue", "()Ljava/lang/Object;"): return "spacebound_method_default_value"
    case ("getGenericType", "()Ljava/lang/reflect/Type;"): return "spacebound_field_generic_type"
    case ("getParameterAnnotations", "()[[Ljava/lang/annotation/Annotation;"):
        return "spacebound_executable_parameter_annotations"
    case ("getAnnotatedType", "()Ljava/lang/reflect/AnnotatedType;"),
        ("getAnnotatedReturnType", "()Ljava/lang/reflect/AnnotatedType;"):
        return "spacebound_member_annotated_type"
    case ("getAnnotatedExceptionTypes", "()[Ljava/lang/reflect/AnnotatedType;"):
        return "spacebound_executable_annotated_exception_types"
    case ("getAnnotatedParameterTypes", "()[Ljava/lang/reflect/AnnotatedType;"):
        return "spacebound_executable_annotated_parameter_types"
    case ("getName", _), ("getDeclaringClass", _), ("getModifiers", _), ("isSynthetic", _):
        return member ? reflectionSupertypeFunction(name: name, descriptor: descriptor) : nil
    default:
        return reflectionSupertypeFunction(name: name, descriptor: descriptor)
    }
}

private func parameterFunction(name: String, descriptor: String) -> String? {
    switch (name, descriptor) {
    case ("getName", "()Ljava/lang/String;"): return "spacebound_parameter_name"
    case ("isNamePresent", "()Z"): return "spacebound_parameter_has_name"
    case ("getType", "()Ljava/lang/Class;"): return "spacebound_parameter_type"
    case ("getParameterizedType", "()Ljava/lang/reflect/Type;"): return "spacebound_parameter_generic_type"
    case ("getDeclaringExecutable", "()Ljava/lang/reflect/Executable;"):
        return "spacebound_parameter_executable"
    case ("getModifiers", "()I"): return "spacebound_parameter_modifiers"
    case ("isVarArgs", "()Z"): return "spacebound_parameter_is_varargs"
    case ("isImplicit", "()Z"): return "spacebound_parameter_is_implicit"
    case ("isSynthetic", "()Z"): return "spacebound_parameter_is_synthetic"
    default: return nil
    }
}

private func recordComponentFunction(name: String, descriptor: String) -> String? {
    switch (name, descriptor) {
    case ("getName", "()Ljava/lang/String;"): return "spacebound_component_name"
    case ("getType", "()Ljava/lang/Class;"): return "spacebound_component_type"
    case ("getGenericType", "()Ljava/lang/reflect/Type;"): return "spacebound_component_generic_type"
    case ("getAccessor", "()Ljava/lang/reflect/Method;"): return "spacebound_component_accessor"
    case ("getDeclaringRecord", "()Ljava/lang/Class;"): return "spacebound_component_record"
    case ("getGenericSignature", "()Ljava/lang/String;"): return "spacebound_component_generic_signature"
    case ("getAnnotatedType", "()Ljava/lang/reflect/AnnotatedType;"): return "spacebound_component_annotated_type"
    case ("getAnnotation", "(Ljava/lang/Class;)Ljava/lang/annotation/Annotation;"):
        return "spacebound_component_annotation"
    case ("getAnnotations", "()[Ljava/lang/annotation/Annotation;"): return "spacebound_component_annotations"
    case ("getDeclaredAnnotations", "()[Ljava/lang/annotation/Annotation;"):
        return "spacebound_component_declared_annotations"
    case ("toString", "()Ljava/lang/String;"): return "spacebound_component_to_string"
    default: return nil
    }
}

/// Methods of `Member` and `AnnotatedElement`, for calls through those
/// interfaces. The runtime looks at the class of the receiver.
func reflectionSupertypeFunction(name: String, descriptor: String) -> String? {
    switch (name, descriptor) {
    case ("getTypeParameters", "()[Ljava/lang/reflect/TypeVariable;"):
        return "spacebound_declaration_type_parameters"
    case ("getName", "()Ljava/lang/String;"): return "spacebound_member_name"
    case ("getDeclaringClass", "()Ljava/lang/Class;"): return "spacebound_member_declaring_class"
    case ("getModifiers", "()I"): return "spacebound_member_modifiers"
    case ("isSynthetic", "()Z"): return "spacebound_member_is_synthetic"
    case ("getAnnotation", "(Ljava/lang/Class;)Ljava/lang/annotation/Annotation;"):
        return "spacebound_element_annotation"
    case ("getDeclaredAnnotation", "(Ljava/lang/Class;)Ljava/lang/annotation/Annotation;"):
        return "spacebound_element_declared_annotation"
    case ("getAnnotations", "()[Ljava/lang/annotation/Annotation;"):
        return "spacebound_element_annotations"
    case ("getDeclaredAnnotations", "()[Ljava/lang/annotation/Annotation;"):
        return "spacebound_element_declared_annotations"
    case ("isAnnotationPresent", "(Ljava/lang/Class;)Z"): return "spacebound_element_has_annotation"
    default: return nil
    }
}

let reflectionSupertypeDeclarations = [
    "declare ptr @spacebound_declaration_type_parameters(ptr)",
    "declare ptr @spacebound_member_name(ptr)",
    "declare ptr @spacebound_member_declaring_class(ptr)",
    "declare i32 @spacebound_member_modifiers(ptr)",
    "declare i32 @spacebound_member_is_synthetic(ptr)",
    "declare ptr @spacebound_element_annotation(ptr, ptr)",
    "declare ptr @spacebound_element_annotations(ptr)",
    "declare ptr @spacebound_element_declared_annotation(ptr, ptr)",
    "declare ptr @spacebound_element_declared_annotations(ptr)",
    "declare i32 @spacebound_element_has_annotation(ptr, ptr)",
]

/// Runtime functions the module prelude declares, which a hook must not
/// declare again.
func isDeclaredInEveryModule(_ function: String) -> Bool {
    [
        "spacebound_default_tostring", "spacebound_object_tostring", "spacebound_exception_get_cause",
        "spacebound_thread_probe", "spacebound_thread_probe_advance",
    ].contains(function)
        || declaredAtomicFunctions.contains(function)
        || reflectionSupertypeDeclarations.contains { $0.contains("@\(function)(") }
}
