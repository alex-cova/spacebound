import ClassFile

/// A member identity includes the return type so bridge methods remain distinct.
public enum ReflectionTarget: Hashable, Sendable {
    case type(String)
    case method(MethodRef)
    case field(owner: String, name: String, descriptor: String)

    public var owner: String {
        switch self {
        case .type(let name), .field(let name, _, _): return name
        case .method(let ref): return ref.className
        }
    }

    public var identity: String {
        switch self {
        case .type(let name): return name
        case .method(let ref): return "\(ref.className).\(ref.name)\(ref.descriptor)"
        case .field(let owner, let name, let descriptor): return "\(owner).\(name):\(descriptor)"
        }
    }
}

public enum ReflectionCapability: String, Sendable {
    case discovery, introspection, invocation, construction, fieldAccess
}

public struct ReflectionOrigin: Hashable, Sendable {
    public static let springComponent = ReflectionOrigin("Spring component")
    public let reason: String
    public let member: MethodRef?
    public let parameter: Int?
    public let property: String?
    public let source: String?
    public let offset: Int?

    public init(
        _ reason: String, member: MethodRef? = nil, parameter: Int? = nil,
        property: String? = nil, source: String? = nil, offset: Int? = nil
    ) {
        self.reason = reason
        self.member = member
        self.parameter = parameter
        self.property = property
        self.source = source
        self.offset = offset
    }
}

public struct ReflectionRequirement: Hashable, Sendable {
    public let target: ReflectionTarget
    public let capability: ReflectionCapability

    public init(_ target: ReflectionTarget, _ capability: ReflectionCapability) {
        self.target = target
        self.capability = capability
    }
}

public typealias ReflectionRequirements = [ReflectionRequirement: Set<ReflectionOrigin>]

extension ReachabilitySession {
    func addReflectionRequirement(_ requirement: ReflectionRequirement, _ origin: ReflectionOrigin) {
        result.reflection[requirement, default: []].insert(origin)
        if !followedReflection.contains(requirement), !queuedReflection.contains(requirement) {
            queuedReflection.insert(requirement)
            reflectionQueue.append(requirement)
        }
    }

    func followReflection(_ requirement: ReflectionRequirement) {
        let owner = requirement.target.owner
        ensureLoaded(owner)
        guard let file = hierarchy.classes[owner] else {
            pendingReflection[owner, default: []].append(requirement)
            return
        }
        noteClass(owner)
        result.namedClasses.insert(owner)
        guard requirement.capability != .discovery else { return }

        // The runtime enumerates whole tables. Inherited public members need
        // their declaring classes' tables, even when no body is callable.
        for name in ancestors(of: owner) where hierarchy.isLoaded(name) && introspectedClasses.insert(name).inserted {
            noteClass(name)
            result.namedClasses.insert(name)
            noteMemberTypes(of: name)
        }
        switch (requirement.target, requirement.capability) {
        case (.method(let ref), .construction) where ref.name == "<init>":
            guard file.methods.contains(where: { $0.name == ref.name && $0.descriptor == ref.descriptor }) else { return }
            noteInitialized(owner)
            noteCall(ref)
        case (.method(let ref), .invocation) where ref.name != "<init>":
            guard let method = file.methods.first(where: { $0.name == ref.name && $0.descriptor == ref.descriptor })
            else { return }
            if method.accessFlags & 0x0008 != 0 {
                noteInitialized(owner, makesObjects: false)
            } else if method.accessFlags & 0x0002 == 0 {
                recordSite(VirtualSite(
                    receiverRoot: owner, name: ref.name, descriptor: ref.descriptor,
                    isInterface: hierarchy.isInterface(owner)))
            }
            noteCall(ref)
        case (.field(_, let name, let descriptor), .fieldAccess):
            if file.fields.contains(where: {
                $0.name == name && $0.descriptor == descriptor && $0.accessFlags & 0x0008 != 0
            }) {
                noteInitialized(owner, makesObjects: false)
            }
        default: break
        }
    }
}
