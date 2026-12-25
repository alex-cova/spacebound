/// What AspectJ uses to weave: jar files, the XML files that configure the
/// weaver, and the texts of its messages. It also unwraps the exceptions of
/// JDBC. Spring only asks it which methods a pointcut names, which needs none
/// of these. A few mistakes in a pointcut do, and end the program.
func isAspectJWeavingClass(_ name: String) -> Bool {
    name.hasPrefix("java/util/zip/Zip") || name.hasPrefix("org/xml/sax/")
        || ["java/sql/SQLException", "java/util/ResourceBundle", "java/text/SimpleDateFormat"].contains(name)
}

/// Spring makes subclasses at run time, unless it finds them made already. It
/// looks for those only in an image, and the property that says so also changes
/// how Spring finds files, so only the classes that make subclasses see it.
func springCallerFunction(caller: String, owner: String, name: String, descriptor: String) -> String? {
    switch (caller, owner, name) {
    case ("org/springframework/context/annotation/ConfigurationClassEnhancer",
        "org/springframework/aot/AotDetector", "useGeneratedArtifacts"),
        ("org/springframework/aop/framework/CglibAopProxy",
            "org/springframework/aot/AotDetector", "useGeneratedArtifacts"),
        ("org/springframework/beans/factory/support/CglibSubclassingInstantiationStrategy$CglibSubclassCreator",
            "org/springframework/aot/AotDetector", "useGeneratedArtifacts"):
        return "spacebound_uses_made_classes"
    case ("org/springframework/cglib/core/AbstractClassGenerator", "java/lang/System", "getProperty")
        where descriptor == "(Ljava/lang/String;)Ljava/lang/String;":
        return "spacebound_property_of_image"
    // Only passed on to the definition of classes.
    case ("org/springframework/cglib/core/ReflectUtils", "java/lang/Class", "getProtectionDomain"):
        return "spacebound_no_protection_domain"
    default: return nil
    }
}
