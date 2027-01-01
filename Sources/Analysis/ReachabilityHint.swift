import ClassFile

/// What one entry of a program's reachability metadata says that reflection
/// needs. The format is the one of GraalVM, and libraries have such files for
/// themselves. Spring writes one for a program during its build.
public struct ReachabilityHint: Equatable, Sendable {
    public struct Method: Equatable, Sendable {
        public var name: String
        /// Such as `(Ljava/lang/String;I)`, or nil for every method of the name.
        public var parameters: String?

        public init(name: String, parameters: String?) {
            self.name = name
            self.parameters = parameters
        }
    }

    /// The class, with slashes.
    public var type: String
    public var source: String?
    /// The entry counts once this class is in the program.
    public var condition: String?
    /// Keep the class and its resource bytes, but run none of its code. Spring
    /// reads the metadata of auto-configurations that its conditions exclude.
    public var presentOnly = false
    public var allConstructors = false
    public var publicConstructors = false
    /// Those of the class itself, and the public ones it inherits.
    public var allMethods = false
    public var publicMethods = false
    public var methods: [Method] = []
    /// Whether `methods` stands for public ones only.
    public var methodsArePublic = false
    /// Field names, or every declared/public field, that reflection reads.
    public var fields: [String] = []
    public var allFields = false
    public var publicFields = false
    /// Query-only entries ask for metadata without making bodies callable.
    public var queryMethods = false
    public var queryPublicMethods = false
    public var queryConstructors = false
    public var queryPublicConstructors = false
    /// Keep the member classes, permitted subclasses and nest members too.
    public var relatedClasses = false
    /// Objects are made without a constructor, as when one is deserialized.
    public var allocates = false
    /// Internal marker for top-level metadata resource entries.
    public var requestsResources = false
    public var resourcePatterns: [String] = []
    public var proxyInterfaces: [String] = []

    public init(type: String, condition: String? = nil) {
        self.type = type
        self.condition = condition
    }

    /// Whether the entry names this method of the class or of `inherited`.
    func includes(_ method: MethodInfo, inherited: Bool) -> Bool {
        let isPublic = method.accessFlags & 0x0001 != 0
        if method.name == "<init>" {
            if !inherited, allConstructors || publicConstructors && isPublic { return true }
        } else if method.name == "<clinit>" {
            return false
        } else if publicMethods && isPublic || allMethods && !inherited {
            return true
        }
        guard !inherited || method.name != "<init>" else { return false }
        return (isPublic || !methodsArePublic) && methods.contains {
            $0.name == method.name && $0.parameters.map(method.descriptor.hasPrefix) != false
        }
    }
}
