import Analysis
import Cache
import ClassFile
import Codegen
import Foundation

/// Fields parsed from `$JAVA_HOME/release` plus the jmod that was opened.
struct JDKRelease: Sendable {
    var implementor: String
    var implementorVersion: String
    var javaRuntimeVersion: String
    var javaVersion: String
    var javaVersionDate: String
    var osArch: String
    var osName: String
    var source: String
    var javaHome: String
    var jmodPath: String
}

struct JDKAdmission: Sendable {
    var release: JDKRelease
    var provenance: [String: OpenJDKClassProvenance]
}

/// OpenJDK classes admitted into every `spacebound build` when a pinned JDK is
/// available. Reachability compiles every reached method on these classes;
/// no `--root` cap like `spacebound lib`.
public let defaultBuildJDKAdmits: [String] = {
    let collections: [String] = [
        "java/lang/Iterable",
        "java/util/Collection",
        "java/util/SequencedCollection",
        "java/util/List",
        "java/util/Set",
        "java/util/Map",
        "java/util/Iterator",
        "java/util/Collections",
        "java/util/Objects",
        "java/util/AbstractSet",
        "java/util/HashSet",
        "java/util/LinkedHashSet",
        "java/util/AbstractMap",
        "java/util/HashMap",
        "java/util/HashMap$Node",
        "java/util/HashMap$TreeNode",
        "java/util/HashMap$EntryIterator",
        "java/util/HashMap$HashIterator",
        "java/util/HashMap$KeyIterator",
        "java/util/HashMap$KeySet",
        "java/util/LinkedHashMap",
        "java/util/IdentityHashMap",
        "java/util/concurrent/CopyOnWriteArrayList",
        "java/util/ImmutableCollections",
        "java/util/ImmutableCollections$AbstractImmutableCollection",
        "java/util/ImmutableCollections$AbstractImmutableSet",
        "java/util/ImmutableCollections$Set12",
        "java/util/ImmutableCollections$Set12$1",
        "java/util/ImmutableCollections$SetN",
        "java/util/ImmutableCollections$SetN$SetNIterator",
        "java/util/ImmutableCollections$List12",
        "java/util/ImmutableCollections$ListN",
        "java/util/ImmutableCollections$ListItr",
        "java/util/ImmutableCollections$MapN",
        "java/util/ImmutableCollections$MapN$1",
        "java/util/ImmutableCollections$MapN$MapNIterator",
        "java/util/KeyValueHolder",
    ]
    let arrayList: [String] = [
        "java/util/ArrayList",
        "java/util/ArrayList$Itr",
        "java/util/ArrayList$ListItr",
        "java/util/AbstractList",
        "java/util/AbstractList$Itr",
        "java/util/AbstractList$ListItr",
        "java/util/AbstractCollection",
        "java/util/Arrays",
        "java/lang/Math",
        "java/util/ConcurrentModificationException",
        "java/lang/RuntimeException",
        "java/lang/Exception",
        "java/lang/Throwable",
        "jdk/internal/util/ArraysSupport",
    ]
    let lang: [String] = [
        "java/lang/Boolean",
        "java/lang/Comparable",
        "java/lang/StackTraceElement",
        "java/lang/StringUTF16",
        "java/io/ObjectStreamField",
        "java/lang/reflect/Type",
        "java/lang/reflect/ParameterizedType",
        "java/lang/Runnable",
        "java/lang/Thread",
        "java/lang/ThreadLocal",
        "java/lang/InheritableThreadLocal",
        "java/lang/ref/Reference",
        "java/lang/ref/WeakReference",
    ]
    let collectionsShells: [String] = [
        "java/util/Collections$EmptySet",
        "java/util/Collections$EmptyList",
        "java/util/Collections$EmptyMap",
        "java/util/Collections$EmptyIterator",
        "java/util/Collections$EmptyListIterator",
        "java/util/HashMap$EntrySet",
        "java/util/Collections$SetFromMap",
        "java/lang/AssertionError",
        "java/lang/Error",
    ]
    return arrayList + collections + collectionsShells + lang
}()

/// Modules besides `java.base` whose classes a default build loads when
/// reachable code first names them, by the start of their names. Of
/// `java.desktop` that is what beans need. The rest draws, prints or plays, and
/// needs native libraries.
let onDemandJDKModules: [(module: String, packages: [String])] = [
    ("java.logging", ["java/util/logging/", "sun/logging/", "sun/util/logging/", "sun/net/www/protocol/http/logging/"]),
    ("jdk.localedata", ["sun/text/resources/ext/CollationData", "sun/util/resources/cldr/ext/"]),
    ("java.security.jgss", ["org/ietf/jgss/", "sun/security/jgss/", "sun/security/krb5/", "javax/security/auth/kerberos/"]),
    ("java.instrument", ["java/lang/instrument/"]),
    ("java.naming", ["javax/naming/", "com/sun/naming/", "com/sun/jndi/"]),
    ("java.net.http", ["java/net/http/", "jdk/internal/net/http/"]),
    ("java.scripting", ["javax/script/"]),
    ("java.compiler", ["javax/lang/model/"]),
    ("jdk.management", ["com/sun/management/"]),
    ("java.management", ["java/lang/management/", "javax/management/", "sun/management/", "com/sun/jmx/"]),
    ("java.xml", ["javax/xml/", "org/w3c/dom/", "org/xml/sax/", "com/sun/org/apache/", "com/sun/java_cup/", "com/sun/xml/internal/", "jdk/xml/internal/"]),
    ("jdk.zipfs", ["jdk/nio/zipfs/"]),
    ("jdk.crypto.ec", ["sun/security/ec/"]),
    ("jdk.random", ["jdk/random/"]),
    ("jdk.httpserver", ["com/sun/net/httpserver/", "sun/net/httpserver/"]),
    ("java.sql", ["java/sql/", "javax/sql/"]),
    ("java.sql.rowset", ["javax/sql/rowset/", "com/sun/rowset/"]),
    ("java.security.sasl", ["javax/security/sasl/", "com/sun/security/sasl/"]),
    ("java.xml.crypto", [
        "javax/xml/crypto/", "org/jcp/xml/dsig/", "com/sun/org/apache/xml/internal/security/",
        "com/sun/org/slf4j/internal/",
    ]),
    ("java.transaction.xa", ["javax/transaction/xa/"]),
    ("java.compiler", ["javax/tools/", "javax/lang/model/", "javax/annotation/processing/"]),
    ("java.scripting", ["javax/script/", "com/sun/tools/script/"]),
    ("jdk.unsupported", ["sun/misc/Unsafe", "sun/misc/Signal"]),
    ("jdk.charsets", ["sun/nio/cs/ext/"]),
    ("jdk.net", ["jdk/net/"]),
    ("jdk.jfr", ["jdk/jfr/"]),
    ("java.rmi", ["java/rmi/", "javax/rmi/ssl/", "sun/rmi/"]),
    ("jdk.naming.dns", ["com/sun/jndi/dns/"]),
    ("jdk.security.auth", ["com/sun/security/auth/"]),
    // Beans look for classes that extend `Component`.
    ("java.desktop", [
        "java/beans/", "com/sun/beans/", "javax/swing/SwingContainer", "java/awt/Component", "java/awt/MenuContainer",
        "java/awt/image/ImageObserver",
        // The parts of a FreeMarker template are tree nodes, for its viewer.
        "javax/swing/tree/MutableTreeNode", "javax/swing/tree/TreeNode",
    ]),
]

/// Classes of `java.base` that a default build leaves out, by the start of
/// their names, and why. It loads every other one, with the classes nested in
/// it, when reachable code first names it, so a class costs nothing in a
/// program that does not use it.
let withheldJDKPackages: [(prefix: String, reason: String)] = [
    ("java/lang/invoke/", "the compiler does the work of method handles and variable handles"),
    ("java/lang/module/", "the runtime knows the modules of the JDK by name"),
    ("java/lang/foreign/", "a preview feature in Java 21"),
    ("jdk/internal/foreign/", "a preview feature in Java 21"),
    ("jdk/internal/vm/", "stacks and threads are the runtime's"),
    ("jdk/internal/module/", "the runtime knows the modules of the JDK by name"),
    ("jdk/internal/loader/", "a native program loads no classes"),
    ("jdk/internal/reflect/", "the runtime calls methods for reflection"),
    ("jdk/internal/classfile/", "writes class files, and there is no JVM to load them"),
    ("jdk/internal/org/objectweb/", "writes class files, and there is no JVM to load them"),
    ("jdk/internal/jimage/", "reads the JDK's runtime image"),
    ("jdk/internal/jrtfs/", "reads the JDK's runtime image"),
    ("sun/launcher/", "starts a JVM"),
]

/// Those that load all the same.
private let admittedAnyway: Set<String> = [
    // Buffers name these types. There are no objects of them.
    "java/lang/foreign/MemorySegment",
    "jdk/internal/foreign/MemorySessionImpl",
    "java/lang/Character$Subset",
    "java/lang/Character$UnicodeBlock",
    "java/lang/Character$UnicodeScript",
    "java/lang/Enum$EnumDesc",
    // The runtime has one layer, and nothing makes a controller.
    "java/lang/ModuleLayer$Controller",
    "java/lang/Runtime$Version",
    "java/lang/Runtime$VersionPattern",
    "java/lang/System$Logger",
    "java/lang/System$Logger$Level",
    "java/lang/System$LoggerFinder",
    "java/lang/Thread$Builder",
    "java/lang/Thread$Builder$OfPlatform",
    "java/lang/Thread$Builder$OfVirtual",
    "java/lang/Thread$State",
    "java/lang/Thread$UncaughtExceptionHandler",
    "java/lang/Character$Subset",
    "java/lang/Character$UnicodeBlock",
    "java/lang/invoke/SerializedLambda",
    "java/lang/invoke/TypeDescriptor",
    "java/lang/invoke/TypeDescriptor$OfField",
    "java/lang/invoke/VarHandle$VarHandleDesc",
    "java/lang/invoke/VarHandle$VarHandleDesc$Kind",
    "java/util/Locale$Builder",
    "java/util/Locale$FilteringMode",
    "java/util/Locale$LanguageRange",
    "jdk/internal/loader/AbstractClassLoaderValue",
    "jdk/internal/loader/AbstractClassLoaderValue$Memoizer",
    "jdk/internal/loader/AbstractClassLoaderValue$Memoizer$RecursiveInvocationException",
    "jdk/internal/loader/AbstractClassLoaderValue$Sub",
    "jdk/internal/loader/ClassLoaderValue",
    "jdk/internal/loader/Resource",
    "jdk/internal/module/Checks",
    "jdk/internal/module/Modules",
    "jdk/internal/module/ModuleLoaderMap",
    "jdk/internal/module/ModuleLoaderMap$Modules",
    "jdk/internal/module/ServicesCatalog$ServiceProvider",
    "jdk/internal/reflect/Reflection",
    "jdk/internal/reflect/ReflectionFactory",
    "jdk/internal/reflect/ReflectionFactory$GetReflectionFactoryAction",
    "jdk/internal/reflect/ConstantPool",
    "jdk/internal/reflect/ConstantPool$Tag",
    "jdk/internal/vm/ThreadContainer",
    "jdk/internal/vm/ThreadContainers",
    "sun/util/logging/PlatformLogger$Bridge",
    "sun/util/logging/PlatformLogger$ConfigurableBridge",
    "sun/util/logging/PlatformLogger$ConfigurableBridge$LoggerConfiguration",
    "sun/util/logging/PlatformLogger$Level",
]

/// The path of a `URLClassLoader`, and method handles, with the classes nested
/// in them. Those with a source in `runtime/java` are Spacebound's.
private let admittedWithNested: Set<String> = [
    "jdk/internal/loader/URLClassPath", "jdk/internal/loader/FileURLMapper",
    "java/lang/invoke/MethodHandle", "java/lang/invoke/MethodHandles", "java/lang/invoke/MethodType",
    "java/lang/invoke/MethodHandleStatics", "java/lang/invoke/MethodTypeForm",
    "java/lang/invoke/WrongMethodTypeException", "java/lang/invoke/InterfaceObjects",
    "java/lang/invoke/CallSite", "java/lang/invoke/ConstantCallSite", "java/lang/invoke/MutableCallSite",
    "java/lang/invoke/VolatileCallSite", "java/lang/invoke/LambdaMetafactory", "java/lang/invoke/MethodHandleProxies",
    "java/lang/invoke/LambdaConversionException",
    // `readResolve` makes a nested PrivilegedExceptionAction.
    "java/lang/invoke/SerializedLambda", "java/lang/invoke/SerializedLambdas", "java/lang/invoke/MethodHandleInfo",
    "java/lang/invoke/DynamicSites",
]

/// Classes of `java.base` that the runtime has in C, with the classes nested
/// in them. Those with fewer methods than the JDK's are the next to replace.
let runtimeJDKClasses: Set<String> = [
    "java/io/IOException",
    "java/io/InterruptedIOException",
    "java/io/UnsupportedEncodingException",
    "java/lang/ArithmeticException",
    "java/lang/ArrayIndexOutOfBoundsException",
    "java/lang/ArrayStoreException",
    "java/lang/Byte",
    "java/lang/Character",
    "java/lang/Class",
    "java/lang/ClassCastException",
    "java/lang/Double",
    "java/lang/Enum",
    "java/lang/ExceptionInInitializerError",
    "java/lang/Float",
    "java/lang/IllegalArgumentException",
    "java/lang/IllegalStateException",
    "java/lang/IndexOutOfBoundsException",
    "java/lang/Integer",
    "java/lang/InternalError",
    "java/lang/InterruptedException",
    "java/lang/Long",
    "java/lang/MatchException",
    "java/lang/Module",
    "java/lang/ModuleLayer",
    "java/lang/NegativeArraySizeException",
    "java/lang/NullPointerException",
    "java/lang/NumberFormatException",
    "java/lang/Object",
    "java/lang/OutOfMemoryError",
    "java/lang/Runtime",
    "java/lang/Short",
    "java/lang/StackOverflowError",
    "java/lang/String",
    "java/lang/StringBuffer",
    "java/lang/StringBuilder",
    "java/lang/StringIndexOutOfBoundsException",
    "java/lang/System",
    "java/lang/Thread",
    "java/lang/UnsupportedOperationException",
    "java/lang/reflect/AccessibleObject",
    "java/lang/reflect/Array",
    "java/lang/reflect/Constructor",
    "java/lang/reflect/Executable",
    "java/lang/reflect/Field",
    "java/lang/reflect/InvocationTargetException",
    "java/lang/reflect/Method",
    "java/lang/reflect/Parameter",
    "java/lang/reflect/Proxy",
    "java/lang/reflect/RecordComponent",
    "java/net/SocketTimeoutException",
    "java/util/NoSuchElementException",
    "java/util/Optional",
    "java/util/Tripwire",
    "jdk/internal/misc/CDS",
]

/// Privileged actions of those classes that stay unloaded, so they abort if
/// reached. Their callers never get to run them.
let leftOutJDKActions: Set<String> = []

/// Why a default build does not load a class of `java.base`, or nil if it does.
func withheldReason(for name: String) -> String? {
    let outer = String(name.prefix { $0 != "$" })
    if leftOutJDKActions.contains(name) { return "a privileged action that never runs" }
    if admittedAnyway.contains(name) || admittedWithNested.contains(outer) { return nil }
    if runtimeJDKClasses.contains(outer) { return "the runtime has it in C" }
    return withheldJDKPackages.first { name.hasPrefix($0.prefix) }?.reason
}

/// Packages of optional JDK modules that a default build does not carry.
/// Under `--missing-classes=runtime`, a reference to one of their classes
/// compiles to the `NoClassDefFoundError` the JVM would throw if the module
/// were absent; PetClinic's optional JAXB/H2 code paths need none of them.
let optionalPlatformPrefixes = [
    "java/awt/", "sun/awt/", "javax/imageio/", "javax/swing/", "sun/swing/", "javax/tools/",
    "javax/lang/model/", "javax/script/", "javax/security/sasl/",
    "jdk/internal/module/",
    // A preview feature in Java 21. Libraries for later versions, such as
    // Netty, ask for the version before they use it.
    "java/lang/foreign/", "jdk/internal/foreign/",
]

func isOptionalPlatformClass(_ name: String) -> Bool {
    isPlatformClassName(name) && optionalPlatformPrefixes.contains { name.hasPrefix($0) }
}

/// Why a package is deliberately withheld from a default build, or nil for a
/// runtime-owned class (which has its own catalog) and for admitted classes.
func withheldPolicyReason(for name: String) -> String? {
    let outer = String(name.prefix { $0 != "$" })
    if leftOutJDKActions.contains(name) || admittedAnyway.contains(name)
        || admittedWithNested.contains(outer) || runtimeJDKClasses.contains(outer)
    {
        return nil
    }
    return withheldJDKPackages.first { name.hasPrefix($0.prefix) }?.reason
}

/// A nested class of a class whose body the runtime replaces wholesale.
/// None of its JDK internals load in a default build.
func isNestedOfRuntimeClass(_ name: String) -> Bool {
    let outer = String(name.prefix { $0 != "$" })
    guard outer != name, !admittedAnyway.contains(name), !admittedWithNested.contains(outer) else {
        return false
    }
    return runtimeJDKClasses.contains(outer)
}

/// The modules in which a default build looks for a class that reachable code
/// names, or none if it does not load the class.
func onDemandModules(of name: String) -> [String] {
    guard isPlatformClassName(name), withheldReason(for: name) == nil else { return [] }
    return ["java.base"] + onDemandJDKModules.filter { $0.packages.contains { name.hasPrefix($0) } }.map(\.module)
}

/// Loads classes from a JDK when reachable code names them. The jmod is indexed at the first
/// request, so builds that never ask do not pay for it.
final class OnDemandJDKCatalog: @unchecked Sendable {
    private let javaHome: String
    /// Holds classes of Spacebound that replace those of the JDK. Their sources
    /// are in `runtime/java`.
    private let replacements: URL
    private let lock = NSLock()
    private var indexes: [String: JmodClassIndex] = [:]
    private var cache: [String: ClassFile] = [:]

    init(javaHome: String, runtimeDirectory: String) {
        self.javaHome = javaHome
        replacements = URL(fileURLWithPath: runtimeDirectory).appendingPathComponent("classes")
    }

    func load(binary name: String) throws -> ClassFile? {
        if MemberClass.contains(name) {
            return try declaration(of: String(name.dropFirst(MemberClass.prefix.count))).map(MemberClass.make)
        }
        let modules = onDemandModules(of: name)
        guard !modules.isEmpty || name.hasSuffix("Methods") else { return nil }
        return try lock.withLock {
            if let cached = cache[name] { return cached }
            let replacement = replacements.appendingPathComponent(name + ".class")
            if let data = try? Data(contentsOf: replacement) {
                let parsed = withoutDeadBranches(try ClassFile.parse(data, source: replacement.path))
                cache[name] = parsed
                return parsed
            }
            for module in modules {
                let index = try indexes[module] ?? JmodClassIndex(javaHome: javaHome, module: module)
                indexes[module] = index
                guard let item = try index.read(name) else { continue }
                let parsed = withoutDeadBranches(try ClassFile.parse(item.data, source: item.entry))
                cache[name] = parsed
                return parsed
            }
            return nil
        }
    }

    /// Whether a class of a JDK module is available to load. Used to tell
    /// optional JDK modules (whose classes the JVM has but the image may not
    /// carry) from classes of the supported modules.
    func canProvide(binary name: String) -> Bool {
        let outer = String(name.prefix { $0 != "$" })
        if runtimeJDKClasses.contains(outer) { return true }
        let modules = onDemandModules(of: name)
        guard !modules.isEmpty else { return false }
        return (try? lock.withLock { () -> Bool in
            let replacement = replacements.appendingPathComponent(name + ".class")
            if FileManager.default.fileExists(atPath: replacement.path) { return true }
            for module in modules {
                let index: JmodClassIndex
                if let known = indexes[module] {
                    index = known
                } else {
                    index = try JmodClassIndex(javaHome: javaHome, module: module)
                    indexes[module] = index
                }
                if index.contains(name) { return true }
            }
            return false
        }) ?? false
    }

    /// A class of `java.base` that the runtime provides instead, for the list
    /// of its members.
    func declaration(of name: String) throws -> ClassFile? {
        try lock.withLock {
            let index = try indexes["java.base"] ?? JmodClassIndex(javaHome: javaHome)
            indexes["java.base"] = index
            return try index.read(name).map { try ClassFile.parse($0.data, source: $0.entry) }
        }
    }

    /// The class file of a class whose code the program does not need.
    func outline(of name: String) throws -> ClassFile? {
        try declaration(of: name) ?? load(binary: name)
    }

    /// Whether this class of the JDK is in no module that a default build takes
    /// classes from, such as `java.applet.Applet` of `java.desktop`.
    func isOutsideModules(_ name: String) -> Bool {
        guard withheldReason(for: name) == nil, onDemandModules(of: name) == ["java.base"] else { return false }
        return lock.withLock {
            guard let index = try? indexes["java.base"] ?? JmodClassIndex(javaHome: javaHome) else { return false }
            indexes["java.base"] = index
            return !index.contains(name)
        }
    }

    /// The `jdkDataFiles` that the classes of a build read.
    func dataFiles(for classes: [String: ClassFile]) throws -> [String: [UInt8]] {
        let needed = jdkDataFiles.filter { !$0.isMade && $0.readers.contains { classes[$0] != nil } }
        guard !needed.isEmpty else { return [:] }
        return try lock.withLock {
            var contents: [String: [UInt8]] = [:]
            for file in needed {
                let index = try indexes[file.module] ?? JmodClassIndex(javaHome: javaHome, module: file.module)
                indexes[file.module] = index
                let paths = index.filePaths.filter(file.matches)
                if paths.isEmpty { throw BuildError.io("the JDK has no file \(file.path) in \(file.module)") }
                for path in paths {
                    let data = try index.readFile(path)
                    contents[path] = path.hasPrefix("conf/") ? data.map(withoutComments) : data
                }
            }
            return contents
        }
    }

    /// Non-class files of on-demand JDK modules that compiled JDK code reads
    /// through the class loader, for the image's resource table: messages, and
    /// the tables of the XML stack. A program with a class of such a module
    /// gets all files of it.
    func classResources(for classes: [String: ClassFile]) throws -> [Resource] {
        let modules: [(name: String, packages: [String])] = [
            ("java.xml", [
                "javax/xml/", "com/sun/org/apache/", "com/sun/xml/internal/", "com/sun/java_cup/",
                "org/w3c/dom/", "org/xml/sax/", "jdk/xml/internal/",
            ]),
            ("java.xml.crypto", ["com/sun/org/apache/xml/internal/security/"]),
            ("java.sql.rowset", ["javax/sql/rowset/", "com/sun/rowset/"]),
            // The table of one charset, and the texts of the `rmiregistry` command.
            ("jdk.charsets", ["sun/nio/cs/ext/SJIS_0213"]),
            ("java.rmi", ["sun/rmi/registry/RegistryImpl"]),
        ]
        let needed = modules.filter { module in
            classes.keys.contains { name in module.packages.contains { name.hasPrefix($0) } }
        }.map(\.name)
        return try lock.withLock {
            var out: [Resource] = []
            for module in needed {
                let index = try indexes[module] ?? JmodClassIndex(javaHome: javaHome, module: module)
                indexes[module] = index
                for path in index.filePaths.sorted() where path.hasPrefix("classes/") {
                    let name = String(path.dropFirst("classes/".count))
                    guard let bytes = try index.readFile(path) else { continue }
                    out.append(Resource(root: module, name: name, data: Data(bytes)))
                }
            }
            return out
        }
    }
}

/// The lines of a properties file that say something. Most of the JDK's are
/// comments.
func withoutComments(_ text: [UInt8]) -> [UInt8] {
    var kept: [UInt8] = []
    var continues = false
    for line in text.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false) {
        let first = line.first { ![UInt8(ascii: " "), UInt8(ascii: "\t"), UInt8(ascii: "\r")].contains($0) }
        guard continues || (first != nil && first != UInt8(ascii: "#") && first != UInt8(ascii: "!")) else { continue }
        kept += line
        kept.append(UInt8(ascii: "\n"))
        continues = !line.reversed().prefix { $0 == UInt8(ascii: "\\") }.count.isMultiple(of: 2)
    }
    return kept
}

/// Explicit `--jdk`, then `JAVA_HOME`, then `java -XshowSettings:properties`.
public func resolveJDKHome(explicit: String?) -> String? {
    if let explicit, !explicit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return URL(fileURLWithPath: explicit).resolvingSymlinksInPath().path
    }
    if let env = ProcessInfo.processInfo.environment["JAVA_HOME"],
        !env.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
        return URL(fileURLWithPath: env).resolvingSymlinksInPath().path
    }
    return discoverJavaHomeFromRuntime()
}

private func discoverJavaHomeFromRuntime() -> String? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = ["java", "-XshowSettings:properties", "-version"]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    do {
        try process.run()
    } catch {
        return nil
    }
    process.waitUntilExit()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    guard let text = String(data: data, encoding: .utf8) else { return nil }
    for line in text.split(whereSeparator: \.isNewline) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("java.home = ") else { continue }
        let home = String(trimmed.dropFirst("java.home = ".count))
            .trimmingCharacters(in: .whitespaces)
        if !home.isEmpty {
            return URL(fileURLWithPath: home).resolvingSymlinksInPath().path
        }
    }
    return nil
}

/// Default admits plus any extra `--admit` names, in stable order without dupes.
func mergedBuildJDKAdmits(extra: [String]) -> [String] {
    var seen = Set<String>()
    var out: [String] = []
    for raw in defaultBuildJDKAdmits + extra.map(binaryClassName) {
        guard !raw.isEmpty, seen.insert(raw).inserted else { continue }
        out.append(raw)
    }
    return out
}

func binaryClassName(_ raw: String) -> String {
    var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if name.hasSuffix(".class") {
        name.removeLast(".class".count)
    }
    return name.replacingOccurrences(of: ".", with: "/")
}

/// `owner.name(descriptor)`. The split is the last `.` before `(`, so
/// dotted (`java.util.ArrayList.add(...)`) and binary
/// (`java/util/ArrayList.<init>()V`) forms both work.
func parseRootSpecifier(_ text: String) throws -> MethodRef {
    guard let paren = text.firstIndex(of: "(") else {
        throw BuildError.io("bad --root `\(text)` (want owner.name(descriptor))")
    }
    let head = text[..<paren]
    let descriptor = String(text[paren...])
    guard descriptor.contains(")") else {
        throw BuildError.io("bad --root `\(text)` (want owner.name(descriptor))")
    }
    guard let dot = head.lastIndex(of: ".") else {
        throw BuildError.io("bad --root `\(text)` (want owner.name(descriptor))")
    }
    let rawOwner = head[..<dot]
    let name = head[head.index(after: dot)...]
    if rawOwner.isEmpty || name.isEmpty {
        throw BuildError.io("bad --root `\(text)` (want owner.name(descriptor))")
    }
    let owner = rawOwner.replacingOccurrences(of: ".", with: "/")
    return MethodRef(className: String(owner), name: String(name), descriptor: descriptor)
}

func canonicalRoot(_ ref: MethodRef) -> String {
    "\(ref.className).\(ref.name)\(ref.descriptor)"
}

/// Load admitted classes from `java.base` and merge them into the universe
/// as ordinary compilable classes. Returns nil when nothing was admitted.
func admitJDKClasses(
    javaHome: String?, names: [String], into universe: inout Universe,
    requireDefaultJDK: Bool = false
) throws -> JDKAdmission? {
    if names.isEmpty {
        return nil
    }
    guard let javaHome, !javaHome.isEmpty else {
        throw BuildError.io("spacebound: --jdk is required when --admit is set")
    }
    let home = URL(fileURLWithPath: javaHome).resolvingSymlinksInPath().path
    let release = try readJDKRelease(javaHome: home)
    if requireDefaultJDK {
        try requireDefaultBuildJDK(release)
    }
    let binaries = names.map(binaryClassName).filter { !$0.isEmpty }
    if binaries.isEmpty {
        throw BuildError.io("spacebound: --admit did not name a class")
    }
    let loaded: (jmodPath: String, classes: [JmodClassBytes])
    do {
        loaded = try JmodLoader.loadJavaBase(javaHome: home, binaryNames: binaries)
    } catch let error as JmodError {
        throw BuildError.io(error.description)
    } catch {
        throw BuildError.io("spacebound: cannot read JDK classes: \(error)")
    }
    var provenance: [String: OpenJDKClassProvenance] = [:]
    let jmodPath = URL(fileURLWithPath: loaded.jmodPath).resolvingSymlinksInPath().path
    for item in loaded.classes {
        let parsed: ClassFile
        do {
            parsed = withoutDeadBranches(try ClassFile.parse(item.data, source: item.entry))
        } catch let error as ClassFileError {
            throw BuildError.io(error.description)
        }
        if parsed.thisClass != item.binaryName {
            throw BuildError.io(
                "spacebound: admitted \(item.binaryName) but \(item.entry) is \(parsed.thisClass)")
        }
        if universe.libNames.contains(parsed.thisClass) {
            throw BuildError.io(
                "spacebound: admitted class \(parsed.thisClass) is already provided by --lib")
        }
        universe.app[parsed.thisClass] = parsed
        universe.all[parsed.thisClass] = parsed
        if !universe.loadOrder.contains(parsed.thisClass) {
            universe.loadOrder.append(parsed.thisClass)
        }
        provenance[parsed.thisClass] = OpenJDKClassProvenance(
            name: parsed.thisClass, entry: item.entry,
            sha256: SHA256.hex([UInt8](item.data)), size: item.data.count)
    }
    universe.hierarchy = ClassHierarchy(classes: universe.all)
    var identity = release
    identity.jmodPath = jmodPath
    identity.javaHome = home
    return JDKAdmission(release: identity, provenance: provenance)
}

/// Load missing superclasses and superinterfaces of admitted JDK classes so
/// assignability can walk loaded chains (e.g. `ListN` → `List`).
func expandJDKHierarchyShells(javaHome: String, runtimeDirectory: String, into universe: inout Universe) throws {
    let home = URL(fileURLWithPath: javaHome).resolvingSymlinksInPath().path
    var pending = Set<String>()
    func consider(_ name: String?) {
        guard let name, !name.isEmpty, universe.app[name] == nil else { return }
        if name.hasPrefix("java/") || name.hasPrefix("jdk/") {
            pending.insert(name)
        }
    }
    // Every loaded class, not just admitted JDK ones: an app class such as a
    // `Properties` subclass needs its JDK supers in the hierarchy, or
    // assignability walks stop at the first unloaded middle. `consider`
    // still pulls java/jdk names only, so non-JDK supers stay external.
    for (_, classFile) in universe.app {
        consider(classFile.superClass)
        for iface in classFile.interfaces { consider(iface) }
    }
    while !pending.isEmpty {
        let batch = pending.sorted()
        pending = []
        // Shells are best-effort hierarchy completion, not admission: a
        // super outside `java.base` (e.g. `java.beans`) has no bytes to
        // load here, so it stays external instead of failing the build.
        // Each retry drops at least one name, so this terminates.
        var remaining = batch
        // The runtime has classes of its own for some of the JDK's.
        var shells: [(data: Data, source: String)] = []
        remaining.removeAll { name in
            let path = runtimeDirectory + "/classes/" + name + ".class"
            guard let data = FileManager.default.contents(atPath: path) else { return false }
            shells.append((data, path))
            return true
        }
        var fetched: [JmodClassBytes]? = remaining.isEmpty ? [] : nil
        while fetched == nil {
            do {
                fetched = try JmodLoader.loadJavaBase(javaHome: home, binaryNames: remaining).classes
            } catch let error as JmodError {
                if case .missingClass(let missing, _) = error {
                    remaining.removeAll { $0 == missing }
                    if remaining.isEmpty { break }
                    continue
                }
                throw BuildError.io(error.description)
            }
        }
        shells += (fetched ?? []).map { ($0.data, $0.entry) }
        for shell in shells {
            let parsed: ClassFile
            do {
                parsed = withoutDeadBranches(try ClassFile.parse(shell.data, source: shell.source))
            } catch let error as ClassFileError {
                throw BuildError.io(error.description)
            }
            guard universe.app[parsed.thisClass] == nil else { continue }
            universe.app[parsed.thisClass] = parsed
            universe.all[parsed.thisClass] = parsed
            if !universe.loadOrder.contains(parsed.thisClass) {
                universe.loadOrder.append(parsed.thisClass)
            }
            consider(parsed.superClass)
            for iface in parsed.interfaces { consider(iface) }
        }
    }
    universe.hierarchy = ClassHierarchy(classes: universe.all)
}

func openJDKIdentity(release: JDKRelease, classes: [OpenJDKClassProvenance]) -> OpenJDKIdentity {
    OpenJDKIdentity(
        implementor: release.implementor, implementorVersion: release.implementorVersion,
        javaRuntimeVersion: release.javaRuntimeVersion, javaVersion: release.javaVersion,
        osArch: release.osArch, osName: release.osName, source: release.source,
        javaHome: release.javaHome, jmod: release.jmodPath, classes: classes)
}

func readJDKRelease(javaHome: String) throws -> JDKRelease {
    let path = URL(fileURLWithPath: javaHome).appendingPathComponent("release").path
    let text: String
    do {
        text = try String(contentsOfFile: path, encoding: .utf8)
    } catch {
        throw BuildError.io(
            "spacebound: cannot read the JDK release file at \(path); default builds need JDK 21; pass --jdk <JDK 21>")
    }
    var fields: [String: String] = [:]
    for raw in text.split(whereSeparator: \.isNewline) {
        let line = raw.trimmingCharacters(in: .whitespaces)
        guard let eq = line.firstIndex(of: "=") else { continue }
        let key = String(line[..<eq])
        var value = String(line[line.index(after: eq)...])
        if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
            value = String(value.dropFirst().dropLast())
        }
        fields[key] = value
    }
    func field(_ key: String) -> String {
        fields[key] ?? ""
    }
    return JDKRelease(
        implementor: field("IMPLEMENTOR"), implementorVersion: field("IMPLEMENTOR_VERSION"),
        javaRuntimeVersion: field("JAVA_RUNTIME_VERSION"), javaVersion: field("JAVA_VERSION"), javaVersionDate: field("JAVA_VERSION_DATE"),
        osArch: field("OS_ARCH"), osName: field("OS_NAME"), source: field("SOURCE"),
        javaHome: javaHome, jmodPath: "")
}

/// The major version in a JDK `release` file's `JAVA_VERSION`.
func javaMajorVersion(_ version: String) -> Int? {
    let text = version.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return nil }
    let parts = text.split(separator: ".", omittingEmptySubsequences: false)
    if parts.first == "1", parts.count > 1, let major = Int(parts[1]), major > 0 {
        return major
    }
    guard let first = parts.first, let major = Int(first), major > 0 else { return nil }
    return major
}

/// Default builds compile `java.base` from a JDK 21 whose class files and
/// runtime behavior the compiler is tested against.
func requireDefaultBuildJDK(_ release: JDKRelease) throws {
    let shown = release.javaVersion.isEmpty ? release.javaRuntimeVersion : release.javaVersion
    guard !release.javaVersion.isEmpty, let major = javaMajorVersion(release.javaVersion) else {
        let found = shown.isEmpty ? "no JAVA_VERSION" : "JAVA_VERSION=\(shown)"
        throw BuildError.io(
            "spacebound: cannot read the JDK version at \(release.javaHome) (\(found) in its release file); "
                + "default builds require JDK 21; pass --jdk <JDK 21>")
    }
    guard major == 21 else {
        let full = release.javaRuntimeVersion.isEmpty
            ? release.javaVersion : "\(release.javaVersion), runtime \(release.javaRuntimeVersion)"
        throw BuildError.io(
            "spacebound: default builds require JDK 21, but \(release.javaHome) is JDK \(major) (\(full)); "
                + "pass --jdk <JDK 21> or --no-default-jdk")
    }
}

/// True when a reached method can dispatch `toString` on an arbitrary
/// object: `Object.toString`, `String.valueOf(Object)`,
/// `PrintStream.println(Object)`, or `StringBuilder.append(Object)`.
/// Those need the synthetic `Object.toString` site so loaded overrides
/// are compiled. `String.toString` and `StringBuilder.toString` are
/// intrinsics and must not pull unrelated overrides such as
/// `AbstractCollection.toString`.
func closureNeedsObjectToString(_ methods: Set<MethodRef>, classes: [String: ClassFile]) -> Bool {
    for ref in methods {
        guard let classFile = classes[ref.className],
            let method = classFile.methods.first(where: {
                $0.name == ref.name && $0.descriptor == ref.descriptor
            }),
            let code = method.code
        else { continue }
        // Runtime replacements are not the bytecode that runs.
        if isIntrinsic(
            owner: ref.className, name: ref.name, descriptor: ref.descriptor,
            isStatic: method.accessFlags & 0x0008 != 0)
        {
            continue
        }
        for insn in code.instructions {
            let index: Int
            switch (insn.opcode, insn.operand) {
            case (.invokestatic, .constantPool(let i)),
                (.invokevirtual, .constantPool(let i)),
                (.invokespecial, .constantPool(let i)):
                index = i
            case (.invokeinterface, .invokeInterface(let i, _)):
                index = i
            default:
                continue
            }
            guard let entry = try? classFile.pool.entry(at: index, source: classFile.thisClass) else {
                continue
            }
            let ownerIndex: Int
            let nameAndType: Int
            switch entry {
            case .methodref(let owner, let nat), .interfaceMethodref(let owner, let nat):
                ownerIndex = owner
                nameAndType = nat
            default:
                continue
            }
            guard let owner = try? classFile.pool.className(at: ownerIndex, source: classFile.thisClass),
                let (name, descriptor) = try? classFile.pool.nameAndType(
                    at: nameAndType, source: classFile.thisClass)
            else { continue }
            if name == "toString", descriptor == "()Ljava/lang/String;",
                insn.opcode != .invokestatic, owner == "java/lang/Object" {
                return true
            }
            if owner == "java/lang/String", name == "valueOf",
                descriptor == "(Ljava/lang/Object;)Ljava/lang/String;" {
                return true
            }
            if owner == "java/io/PrintStream", name == "println", descriptor == "(Ljava/lang/Object;)V" {
                return true
            }
            if owner == "java/lang/StringBuilder", name == "append",
                descriptor == "(Ljava/lang/Object;)Ljava/lang/StringBuilder;" {
                return true
            }
        }
    }
    return false
}

/// Texts of which a program has some that are no constants, so that everything
/// they can lead to is part of it.
struct OpenTexts: OptionSet {
    let rawValue: Int
    static let formats = OpenTexts(rawValue: 1)
    static let patterns = OpenTexts(rawValue: 2)

    init(rawValue: Int) { self.rawValue = rawValue }

    /// Those of the program that `result` is for. It still has them with more
    /// entries, so asking again is not needed.
    init(_ result: ReachabilityResult) {
        self = []
        if reachesFormatPrint(result.methods), !result.deadInvokes.contains(where: isFormatArm) { insert(.formats) }
        if reachesPattern(result.methods), result.deadInvokes.isDisjoint(with: maximumPatternSuppression) {
            insert(.patterns)
        }
    }
}

/// Reachability that drops `FormatSpecifier` arms a constant format string
/// never takes, and what constant regular expressions don't use. Starts from
/// every optional arm so a format string inside a dead arm cannot force that
/// arm back on. A text that is not a constant clears its set and matches an
/// unspecialized closure: see `OpenTexts`. `includeObjectToString` still turns
/// on when the closure calls `Object.toString` or `valueOf`.
func computeProgramReachability(
    entries: [MethodRef], classes: [String: ClassFile], includeObjectToString: Bool = true,
    skipBody: ((MethodRef, MethodInfo) -> Bool)? = nil,
    externalOwnerSites: Bool = true
) -> ReachabilityResult {
    var copy = classes
    return computeProgramReachability(
        entries: entries, classes: &copy, includeObjectToString: includeObjectToString,
        skipBody: skipBody, loadClass: nil, externalOwnerSites: externalOwnerSites)
}

func computeProgramReachability(
    entries: [MethodRef], classes: inout [String: ClassFile], includeObjectToString: Bool = true,
    skipBody: ((MethodRef, MethodInfo) -> Bool)? = nil,
    loadClass: ClassLoadHook? = nil,
    externalOwnerSites: Bool = true,
    openTexts: OpenTexts = [],
    keepsNamedConstructors: Bool = false,
    namedTextClasses: Set<String>? = nil,
    sameArchive: ((String, String) -> Bool)? = nil,
    expressions: ExpressionNames = ExpressionNames(),
    hints: [ReachabilityHint] = [],
    findServiceProviders: @escaping () -> [String: [String]] = { [:] },
    findClasses: @escaping (_ prefix: String) -> [String] = { _ in [] }
) -> ReachabilityResult {
    // The formatter loads on demand. Its body tells which calls can go, before
    // the first pass loads what they need.
    let specifier = "java/util/Formatter$FormatSpecifier"
    let formatter = classes[specifier] ?? (try? loadClass?(specifier)) ?? nil
    var formats = maximumFormatSuppression(classes: formatter.map { [specifier: $0] } ?? classes)
    if openTexts.contains(.formats) || !expressions.methods.isDisjoint(with: ["format", "formatted", "printf"]) {
        formats = []
    }
    // An expression of Spring can have a regular one, and its own operator for it.
    let patterns = openTexts.contains(.patterns) || !expressions.isEmpty ? [] : maximumPatternSuppression

    func makeSession(
        classes: [String: ClassFile], dead: Set<DeadInvoke>, includeToString: Bool
    ) -> ReachabilitySession {
        ReachabilitySession(
            entries: entries, classes: classes, includeObjectToString: includeToString,
            skipBody: skipBody, deadInvokes: dead, loadClass: loadClass,
            externalOwnerSites: externalOwnerSites,
            keepsNamedConstructors: keepsNamedConstructors, namedTextClasses: namedTextClasses,
            sameArchive: sameArchive, expressions: expressions, hints: hints,
            stopsAt: endsProgram(caller:owner:member:), hasRuntimeBody: hasRuntimeBody,
            findServiceProviders: findServiceProviders, findClasses: findClasses)
    }

    if formats.isEmpty && patterns.isEmpty {
        let session = ReachabilitySession(
            entries: entries, classes: classes, includeObjectToString: includeObjectToString,
            skipBody: skipBody, deadInvokes: [], loadClass: loadClass,
            externalOwnerSites: externalOwnerSites,
            keepsNamedConstructors: keepsNamedConstructors, namedTextClasses: namedTextClasses,
            sameArchive: sameArchive, expressions: expressions, hints: hints,
            stopsAt: endsProgram(caller:owner:member:), hasRuntimeBody: hasRuntimeBody,
            findServiceProviders: findServiceProviders, findClasses: findClasses)
        let result = session.run(deadInvokes: [], includeObjectToString: includeObjectToString)!
        classes = session.loadedClasses
        return result
    }
    var dead = formats.union(patterns)
    var includeToString = includeObjectToString
    var session = makeSession(classes: classes, dead: dead, includeToString: includeToString)
    for _ in 0 ..< 8 {
        // A suppression set that only shrinks adds edges, and turning on
        // `Object.toString` adds a site: continue the same session. Anything
        // removed starts over, because a reachable method would have to go.
        let reachability: ReachabilityResult
        if let continued = session.run(deadInvokes: dead, includeObjectToString: includeToString) {
            reachability = continued
        } else {
            session = makeSession(classes: classes, dead: dead, includeToString: includeToString)
            reachability = session.run(deadInvokes: dead, includeObjectToString: includeToString)!
        }
        classes = session.loadedClasses
        if !includeToString && closureNeedsObjectToString(reachability.methods, classes: classes) {
            includeToString = true
            continue
        }
        var next = Set<DeadInvoke>()
        if !formats.isEmpty {
            if !reachesFormatPrint(reachability.methods) {
                next.formUnion(formats)
            } else if case .suppress(let arms) = formatSuppression(
                methods: reachability.methods, classes: classes, entries: Set(entries))
            {
                next.formUnion(arms)
            }
        }
        if !patterns.isEmpty {
            if !reachesPattern(reachability.methods) {
                next.formUnion(patterns)
            } else if case .suppress(let parts) = patternSuppression(
                methods: reachability.methods, classes: classes, entries: Set(entries))
            {
                next.formUnion(parts)
            }
        }
        if next == dead { return reachability }
        dead = next
    }
    let finalSession = makeSession(classes: classes, dead: [], includeToString: true)
    let result = finalSession.run(deadInvokes: [], includeObjectToString: true)!
    classes = finalSession.loadedClasses
    return result
}
