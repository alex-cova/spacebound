import ClassFile

/// The server of management beans reads the interface of a bean, and calls its
/// methods by reflection.
private let beanIntrospector = "com/sun/jmx/mbeanserver/MBeanIntrospector"

let managementFactory = "java/lang/management/ManagementFactory"
/// The provider of `jdk.management`, whose beans have the interfaces of
/// `com.sun.management`. The JDK finds it as a service. See
/// `spacebound_service_module_provider`.
let managementProvider = "com/sun/management/internal/PlatformMBeanProviderImpl"

extension ReachabilitySession {
    /// Called for each new class.
    func noteManagementBean(_ name: String) {
        if name == beanIntrospector {
            introspectsBeans = true
            for known in classOrder { keepBeanInterface(known) }
        } else if introspectsBeans {
            keepBeanInterface(name)
        }
    }

    private func keepBeanInterface(_ name: String) {
        guard name.hasSuffix("MBean") || name.hasSuffix("MXBean"), hierarchy.isInterface(name) else { return }
        keepPublicMethods(ofBeanType: name, andOfTheirTypes: name.hasSuffix("MXBean"))
    }

    /// An `MXBean` gives out each object as the values of its getters, and so on
    /// for the objects in it.
    private func keepPublicMethods(ofBeanType name: String, andOfTheirTypes: Bool) {
        guard beanTypes.insert(name).inserted else { return }
        ensureLoaded(name)
        guard let file = hierarchy.classes[name] else { return }
        let methods = file.methods.filter { $0.accessFlags & 0x0001 != 0 && !$0.name.hasPrefix("<") }
        var hint = ReachabilityHint(type: name)
        hint.methods = Set(methods.map(\.name)).sorted().map { .init(name: $0, parameters: nil) }
        hint.methodsArePublic = true
        follow(hint)
        guard andOfTheirTypes else { return }
        let types = Set(methods.flatMap { descriptorClassNames($0.descriptor) } + file.classesInSignatures(ofMembers: true))
        for type in types.sorted() where !hasOwnOpenType(type) {
            keepPublicMethods(ofBeanType: type, andOfTheirTypes: true)
        }
    }

    /// Texts, numbers, dates and collections stay as they are, or have rules of
    /// their own.
    private func hasOwnOpenType(_ name: String) -> Bool {
        name.hasPrefix("java/util/") || name.hasPrefix("java/math/") || name.hasPrefix("javax/management/")
            || name.hasPrefix("java/lang/") && !name.hasPrefix("java/lang/management/")
    }
}
