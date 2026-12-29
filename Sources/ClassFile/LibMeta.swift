/// Precompiled-library metadata (`.sbmeta`): everything a later build
/// needs about library classes it does not compile. Implementations live
/// in the sibling archive; this file carries hierarchy, members, and the
/// vtable slot table the library was compiled with, so consumers reproduce
/// identical layouts and numbering.
public struct LibMember: Sendable, Codable, Hashable {
    public var name: String
    public var descriptor: String
    public var accessFlags: UInt16

    public init(name: String, descriptor: String, accessFlags: UInt16) {
        self.name = name
        self.descriptor = descriptor
        self.accessFlags = accessFlags
    }
}

public struct LibClassMeta: Sendable, Codable, Hashable {
    public var name: String
    public var superClass: String?
    public var interfaces: [String]
    public var accessFlags: UInt16
    public var fields: [LibMember]
    /// Methods compiled into the sibling archive (and abstract/native
    /// declarations that have no body to compile).
    public var methods: [LibMember]
    /// Concrete methods whose declaration callers need for resolution, but
    /// whose bodies are not in this archive (pack closures trap if reached).
    /// They are deliberately not in `methods`, so a reachable call still gets
    /// an actionable missing-library diagnostic.
    public var uncompiledMethods: [LibMember]?

    public init(
        name: String, superClass: String?, interfaces: [String], accessFlags: UInt16,
        fields: [LibMember], methods: [LibMember],
        uncompiledMethods: [LibMember]? = nil
    ) {
        self.name = name
        self.superClass = superClass
        self.interfaces = interfaces
        self.accessFlags = accessFlags
        self.fields = fields
        self.methods = methods
        self.uncompiledMethods = uncompiledMethods
    }
}

public struct LibSlot: Sendable, Codable, Hashable {
    public var name: String
    public var descriptor: String

    public init(name: String, descriptor: String) {
        self.name = name
        self.descriptor = descriptor
    }
}

/// One entry of a library's compact (shared) vtable numbering. Signatures
/// that no single class has together may share an index, so the table is a
/// map rather than an ordered array. Dependency packs record this map so
/// consumers compile new modules with the same slot numbers.
public struct LibVtableNumber: Sendable, Codable, Hashable {
    public var name: String
    public var descriptor: String
    public var index: Int

    public init(name: String, descriptor: String, index: Int) {
        self.name = name
        self.descriptor = descriptor
        self.index = index
    }
}

/// One class file taken from a pinned OpenJDK `java.base` jmod.
public struct OpenJDKClassProvenance: Sendable, Codable {
    public var name: String
    public var entry: String
    public var sha256: String
    public var size: Int
    /// JMOD module the entry came from, when it is not `java.base` (or
    /// `runtime` for Spacebound's runtime-overlay class files).
    public var module: String?

    public init(name: String, entry: String, sha256: String, size: Int, module: String? = nil) {
        self.name = name
        self.entry = entry
        self.sha256 = sha256
        self.size = size
        self.module = module
    }
}

/// Runtime capabilities a library's compiled bodies depend on. A consumer
/// build must register the same launcher tables (generic reflection, charset
/// conversions, resources, proxy dispatch) even though it does not scan the
/// library's method bodies.
public struct LibRuntimeFeatures: Sendable, Codable, Hashable {
    public var readsGenerics: Bool
    public var convertsCharsets: Bool
    public var findsResources: Bool
    public var makesProxies: Bool

    public init(
        readsGenerics: Bool = false, convertsCharsets: Bool = false,
        findsResources: Bool = false, makesProxies: Bool = false
    ) {
        self.readsGenerics = readsGenerics
        self.convertsCharsets = convertsCharsets
        self.findsResources = findsResources
        self.makesProxies = makesProxies
    }

    public mutating func merge(_ other: LibRuntimeFeatures) {
        readsGenerics = readsGenerics || other.readsGenerics
        convertsCharsets = convertsCharsets || other.convertsCharsets
        findsResources = findsResources || other.findsResources
        makesProxies = makesProxies || other.makesProxies
    }
}

/// Identity of the OpenJDK build an archive was compiled from.
/// Recorded beside the target triple and runtime ABI. Absent on
/// libraries that did not admit JDK classes.
public struct OpenJDKIdentity: Sendable, Codable {
    public var implementor: String
    public var implementorVersion: String
    public var javaRuntimeVersion: String
    public var javaVersion: String
    public var osArch: String
    public var osName: String
    public var source: String
    public var javaHome: String
    public var jmod: String
    public var classes: [OpenJDKClassProvenance]

    public init(
        implementor: String, implementorVersion: String, javaRuntimeVersion: String,
        javaVersion: String, osArch: String, osName: String, source: String,
        javaHome: String, jmod: String, classes: [OpenJDKClassProvenance]
    ) {
        self.implementor = implementor
        self.implementorVersion = implementorVersion
        self.javaRuntimeVersion = javaRuntimeVersion
        self.javaVersion = javaVersion
        self.osArch = osArch
        self.osName = osName
        self.source = source
        self.javaHome = javaHome
        self.jmod = jmod
        self.classes = classes
    }
}

public struct LibMeta: Sendable, Codable {
    /// Schema version. Readers reject anything else.
    public var format: Int
    /// Sibling archive file name (resolved next to the `.sbmeta`).
    public var archive: String
    public var classes: [LibClassMeta]
    /// Full ordered vtable slot table used when compiling the library.
    /// Consumers seed their numbering with these, in `--lib` order, then
    /// append new methods — so slots agree across artifacts.
    public var vtableSlots: [LibSlot]
    /// Compact shared numbering used by newer dependency packs. When present,
    /// consumers use these exact numbers instead of the linear table and add
    /// their own signatures above the highest recorded index.
    public var vtableNumbers: [LibVtableNumber]?
    /// Runtime capabilities the archive's bodies depend on.
    public var features: LibRuntimeFeatures?
    /// Target triple this archive was compiled for. Nil on metadata
    /// written before phase 9.
    public var target: String?
    /// `Toolchain.runtimeABIVersion` at compile time.
    public var runtimeABI: Int?
    /// Pinned OpenJDK build, when the archive admits JDK classes.
    public var openjdk: OpenJDKIdentity?
    /// Reachability roots (`owner.name(descriptor)`), when the library
    /// was compiled from roots rather than every coded method.
    public var roots: [String]?
    /// SHA-256 of the archive written with this metadata. Consumers refuse
    /// an archive that does not match.
    public var archiveSha256: String?

    public init(
        format: Int, archive: String, classes: [LibClassMeta], vtableSlots: [LibSlot],
        target: String? = nil, runtimeABI: Int? = nil, openjdk: OpenJDKIdentity? = nil,
        roots: [String]? = nil, archiveSha256: String? = nil,
        vtableNumbers: [LibVtableNumber]? = nil, features: LibRuntimeFeatures? = nil
    ) {
        self.format = format
        self.archive = archive
        self.classes = classes
        self.vtableSlots = vtableSlots
        self.vtableNumbers = vtableNumbers
        self.features = features
        self.target = target
        self.runtimeABI = runtimeABI
        self.openjdk = openjdk
        self.roots = roots
        self.archiveSha256 = archiveSha256
    }

    private enum CodingKeys: String, CodingKey {
        case format, archive, classes, vtableSlots, vtableNumbers, features, target, runtimeABI, openjdk, roots, archiveSha256
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        format = try container.decode(Int.self, forKey: .format)
        archive = try container.decode(String.self, forKey: .archive)
        classes = try container.decode([LibClassMeta].self, forKey: .classes)
        vtableSlots = try container.decode([LibSlot].self, forKey: .vtableSlots)
        vtableNumbers = try container.decodeIfPresent([LibVtableNumber].self, forKey: .vtableNumbers)
        features = try container.decodeIfPresent(LibRuntimeFeatures.self, forKey: .features)
        target = try container.decodeIfPresent(String.self, forKey: .target)
        runtimeABI = try container.decodeIfPresent(Int.self, forKey: .runtimeABI)
        openjdk = try container.decodeIfPresent(OpenJDKIdentity.self, forKey: .openjdk)
        roots = try container.decodeIfPresent([String].self, forKey: .roots)
        archiveSha256 = try container.decodeIfPresent(String.self, forKey: .archiveSha256)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(format, forKey: .format)
        try container.encode(archive, forKey: .archive)
        try container.encode(classes, forKey: .classes)
        try container.encode(vtableSlots, forKey: .vtableSlots)
        try container.encodeIfPresent(vtableNumbers, forKey: .vtableNumbers)
        try container.encodeIfPresent(features, forKey: .features)
        try container.encodeIfPresent(target, forKey: .target)
        try container.encodeIfPresent(runtimeABI, forKey: .runtimeABI)
        try container.encodeIfPresent(openjdk, forKey: .openjdk)
        try container.encodeIfPresent(roots, forKey: .roots)
        try container.encodeIfPresent(archiveSha256, forKey: .archiveSha256)
    }
}

public enum LibMetaError: Error, Sendable {
    case unsupportedFormat(Int)
    case corrupt(String)
}

/// A `ClassFile` view of library metadata: hierarchy, member lists, and
/// field descriptors are real; there is no bytecode (`code` is nil), so
/// analysis and codegen never touch these — resolution, field layout,
/// clinit detection, and vtable numbering do.
public func syntheticClassFile(from meta: LibClassMeta) -> ClassFile {
    ClassFile(
        minorVersion: 0, majorVersion: 0, accessFlags: meta.accessFlags,
        thisClass: meta.name, superClass: meta.superClass, interfaces: meta.interfaces,
        fields: meta.fields.map {
            FieldInfo(
                accessFlags: $0.accessFlags, name: $0.name, descriptor: $0.descriptor, attributes: [])
        },
        methods: (meta.methods + (meta.uncompiledMethods ?? [])).map {
            MethodInfo(
                accessFlags: $0.accessFlags, name: $0.name, descriptor: $0.descriptor,
                attributes: [], code: nil)
        },
        attributes: [], pool: ConstantPool(entries: [nil]),
        bootstrapMethods: [])
}
