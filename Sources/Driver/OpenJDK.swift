import Analysis
import Cache
import ClassFile
import Codegen
import Foundation
import BuildSupport

/// Fields parsed from `$JAVA_HOME/release` plus the file that classes came from.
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
    var platformSource: String = ""
}

/// What the JDK of a build says where its updates differ, for the runtime to
/// say the same. A version number does not tell which update changed it.
struct JDKMessages {
    var execSaysErrorEquals = false
    var viewAccessUnnamed = false
    var viewHeapPlainOnly = false
    var numberMessageKeepsBlanks = false
}

func jdkMessages(javaHome: String?, catalog: OnDemandJDKCatalog?) throws -> JDKMessages {
    var messages = JDKMessages()
    guard let javaHome else { return messages }
    // The text is in the native library that starts programs.
    for library in ["lib/libjava.dylib", "lib/libjava.so"] {
        let url = URL(fileURLWithPath: javaHome).appendingPathComponent(library)
        guard let data = try? Data(contentsOf: url) else { continue }
        messages.execSaysErrorEquals = data.range(of: Data("error=%d, %s".utf8)) != nil
    }
    // A newer `VarForm` names the access mode in its exception.
    if let form = try catalog?.declaration(of: "java/lang/invoke/VarForm") {
        messages.viewAccessUnnamed = !form.pool.allEntries(source: form.thisClass).contains {
            if case .utf8("valueFromOrdinal") = $0.entry { return true }
            return false
        }
    }
    // Every view class has the same check.
    if let view = try catalog?.declaration(of: "java/lang/invoke/VarHandleByteArrayAsInts$ByteBufferHandle") {
        messages.viewHeapPlainOnly = view.methods.contains { $0.name == "checkNullHeapBase" }
    }
    // A newer parser takes the type too, and quotes its input untrimmed.
    if let parser = try catalog?.declaration(of: "jdk/internal/math/FloatingDecimal") {
        messages.numberMessageKeepsBlanks = parser.methods.contains {
            $0.name == "readJavaFormatString" && $0.descriptor.hasPrefix("(Ljava/lang/String;I)")
        }
    }
    return messages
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
    ("jdk.management", ["com/sun/management/", "jdk/management/"]),
    ("java.management", ["java/lang/management/", "javax/management/", "sun/management/", "com/sun/jmx/"]),
    ("java.xml", ["javax/xml/", "org/w3c/dom/", "org/xml/sax/", "com/sun/org/apache/", "com/sun/java_cup/", "com/sun/xml/internal/", "jdk/xml/internal/"]),
    ("jdk.zipfs", ["jdk/nio/zipfs/"]),
    ("jdk.random", ["jdk/random/"]),
    ("jdk.httpserver", ["com/sun/net/httpserver/", "sun/net/httpserver/"]),
    ("jdk.crypto.ec", ["sun/security/ec/"]),
    ("java.xml.crypto", ["javax/xml/crypto/", "org/jcp/xml/", "com/sun/org/apache/xml/internal/security/", "com/sun/org/slf4j/internal/"]),
    ("java.sql", ["java/sql/", "javax/sql/"]),
    ("java.sql.rowset", ["javax/sql/rowset/", "com/sun/rowset/"]),
    ("java.security.sasl", ["javax/security/sasl/", "com/sun/security/sasl/"]),
    ("java.transaction.xa", ["javax/transaction/xa/"]),
    ("java.compiler", ["javax/tools/", "javax/lang/model/", "javax/annotation/processing/"]),
    ("java.scripting", ["javax/script/", "com/sun/tools/script/"]),
    ("jdk.unsupported", ["sun/misc/Unsafe", "sun/misc/Signal"]),
    ("jdk.charsets", ["sun/nio/cs/ext/"]),
    ("jdk.net", ["jdk/net/"]),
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
    "jdk/internal/module/ModuleLoaderMap",
    "jdk/internal/module/ModuleLoaderMap$Modules",
    "jdk/internal/module/ServicesCatalog$ServiceProvider",
    "jdk/internal/reflect/Reflection",
    "jdk/internal/reflect/ReflectionFactory",
    "jdk/internal/reflect/ConstantPool",
    "jdk/internal/reflect/ConstantPool$Tag",
    "jdk/internal/vm/ContinuationSupport",
    "jdk/internal/vm/ScopedValueContainer",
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

/// Loads classes from a JDK when reachable code names them.
final class OnDemandJDKCatalog: @unchecked Sendable {
    let platform: any PlatformModuleProvider
    /// Holds classes of Spacebound that replace those of the JDK. Their sources
    /// are in `runtime/java`.
    private let replacements: URL
    /// The release of the JDK, which some replacements differ by.
    private let feature: Int
    private let lock = NSLock()
    private var cache: [String: ClassFile] = [:]
    /// Parsed by `prepare`, and not yet asked for.
    private var prepared: [String: ClassFile] = [:]
    /// Classes of the JDK that are there and could not be read, by name.
    /// Reachability takes a class that fails to load for an absent one, so the
    /// build asks for these before it believes that.
    private var failures: [String: String] = [:]

    init(platform: any PlatformModuleProvider, runtimeDirectory: String) {
        self.platform = platform
        replacements = URL(fileURLWithPath: runtimeDirectory).appendingPathComponent("classes")
        feature = featureRelease(javaHome: platform.javaHome)
    }

    var loadFailures: [String] {
        lock.withLock { failures.sorted { $0.key < $1.key }.map(\.value) }
    }

    /// Runs with `lock` held.
    private func recording<T>(_ name: String, _ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch {
            let text = String(describing: error)
            failures[name] = text.hasPrefix("spacebound: ")
                ? text : "spacebound: cannot load \(name) from the JDK: \(text)"
            throw error
        }
    }

    /// The class of the first of `modules` that has it. Runs with `lock` held.
    private func parse(_ name: String, in modules: [String]) throws -> ClassFile? {
        try recording(name) {
            for module in modules {
                guard let data = try platform.readClass(name, in: module) else { continue }
                return try ClassFile.parse(data, source: "classes/\(name).class")
            }
            return nil
        }
    }

    func load(binary name: String) throws -> ClassFile? {
        if MemberClass.contains(name) {
            return try declaration(of: String(name.dropFirst(MemberClass.prefix.count))).map(MemberClass.make)
        }
        let modules = onDemandModules(of: name)
        guard !modules.isEmpty || name.hasSuffix("Methods") else { return nil }
        return try lock.withLock {
            if let cached = cache[name] { return cached }
            if let ready = prepared.removeValue(forKey: name) {
                cache[name] = ready
                return ready
            }
            guard let parsed = try recording(name, { try read(name, in: modules) }) else { return nil }
            cache[name] = parsed
            return parsed
        }
    }

    /// The class that `load` gives: a replacement, or else that of the first
    /// of `modules` that has it.
    private func read(_ name: String, in modules: [String]) throws -> ClassFile? {
        let replacement = replacementClass(name, in: replacements, feature: feature)
        if let data = try? Data(contentsOf: replacement) {
            return withoutDeadBranches(try ClassFile.parse(data, source: replacement.path))
        }
        for module in modules {
            guard let data = try platform.readClass(name, in: module) else { continue }
            return withoutDeadBranches(try ClassFile.parse(data, source: "classes/\(name).class"))
        }
        return nil
    }

    /// Parse classes that are going to be asked for, by `jobs` threads. As
    /// `LazyClassCatalog.prepare`.
    func prepare(_ names: [String], jobs: Int) {
        let wanted = lock.withLock {
            names.compactMap { name -> (String, [String])? in
                guard !MemberClass.contains(name), cache[name] == nil, prepared[name] == nil else { return nil }
                let modules = onDemandModules(of: name)
                return modules.isEmpty && !name.hasSuffix("Methods") ? nil : (name, modules)
            }
        }
        let parsed = (try? parallelMap(items: wanted, width: jobs) { name, modules in
            (name, try? self.read(name, in: modules))
        }) ?? []
        lock.withLock {
            for case (let name, let file??) in parsed where cache[name] == nil { prepared[name] = file }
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
        return lock.withLock {
            let replacement = replacements.appendingPathComponent(name + ".class")
            if FileManager.default.fileExists(atPath: replacement.path) { return true }
            do {
                return try recording(name) { try modules.contains { try platform.containsClass(name, in: $0) } }
            } catch {
                // Not known to be absent; `loadFailures` stops the build.
                return true
            }
        }
    }

    /// The module that would have this class, if the JDK does not have the module.
    func absentModule(of name: String) -> String? {
        guard let module = onDemandModules(of: name).dropFirst().first(where: { !platform.hasModule($0) }),
            !canProvide(binary: name)
        else { return nil }
        return module
    }

    /// A class of `java.base` that the runtime provides instead, for the list
    /// of its members.
    func declaration(of name: String) throws -> ClassFile? {
        try lock.withLock { try parse(name, in: ["java.base"]) }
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
            do {
                return try recording(name) { try !platform.containsClass(name, in: "java.base") }
            } catch {
                return false
            }
        }
    }

    /// The `jdkDataFiles` that the classes of a build read.
    func dataFiles(for classes: [String: ClassFile]) throws -> [String: [UInt8]] {
        let needed = jdkDataFiles.filter { !$0.isMade && $0.readers.contains { classes[$0] != nil } }
        var contents: [String: [UInt8]] = [:]
        for file in needed {
            var found: [(path: String, data: Data?)] = []
            if file.path.hasPrefix("classes/") {
                for resource in try platform.resourcePaths(in: file.module)
                where file.matches("classes/" + resource) {
                    found.append(("classes/" + resource, try platform.readResource(resource, in: file.module)))
                }
            } else if let data = try platform.readRuntimeFile(file.path, in: file.module) {
                found.append((file.path, data))
            }
            if found.isEmpty { throw BuildError.io("the JDK has no file \(file.path) in \(file.module)") }
            for (path, data) in found {
                contents[path] = data.map { path.hasPrefix("conf/") ? withoutComments([UInt8]($0)) : [UInt8]($0) }
            }
        }
        return contents
    }

    /// Non-class files of on-demand JDK modules that compiled JDK code reads
    /// through the class loader, for the image's resource table. The XML
    /// stacks load message and entity tables from their modules; include a
    /// module's non-class files when any of its classes are in the program.
    func classResources(for classes: [String: ClassFile]) throws -> [Resource] {
        let modules = [
            "java.xml": [
                "javax/xml/", "com/sun/org/apache/", "com/sun/xml/internal/", "com/sun/java_cup/",
                "org/w3c/dom/", "org/xml/sax/", "jdk/xml/internal/",
            ],
            "java.xml.crypto": ["javax/xml/crypto/", "org/jcp/xml/", "com/sun/org/apache/xml/internal/security/"],
            "java.sql.rowset": ["javax/sql/rowset/", "com/sun/rowset/"],
            // The table of one charset, and the texts of the `rmiregistry` command.
            "jdk.charsets": ["sun/nio/cs/ext/SJIS_0213"],
            "java.rmi": ["sun/rmi/registry/RegistryImpl"],
        ]
        var out: [Resource] = []
        for (module, prefixes) in modules.sorted(by: { $0.key < $1.key })
        where classes.keys.contains(where: { name in prefixes.contains { name.hasPrefix($0) } }) {
            for name in try platform.resourcePaths(in: module) {
                guard let data = try platform.readResource(name, in: module) else { continue }
                out.append(Resource(root: module, name: name, data: data))
            }
        }
        return out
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

/// One class read from the JDK (or Spacebound's runtime overlay).
private struct AdmittedClassBytes {
    var name: String
    var entry: String
    var data: Data
    var module: String?
    var jmodPath: String
}

/// Find classes in the pinned JDK's modules (any that a default build uses)
/// or in the runtime overlay. This keeps library compilation consistent with
/// builds, which load the same classes on demand.
private func loadAdmittedJDKClasses(
    platform: any PlatformModuleProvider, runtimeDirectory: String?, binaries: [String]
) throws -> (jmodPath: String, classes: [AdmittedClassBytes]) {
    func path(_ module: String) -> String {
        URL(fileURLWithPath: platform.location(ofModule: module)).resolvingSymlinksInPath().path
    }
    let basePath = path("java.base")
    let runtimeClasses = runtimeDirectory.map {
        URL(fileURLWithPath: $0).appendingPathComponent("classes")
    }
    var classes: [AdmittedClassBytes] = []
    for name in binaries {
        let entry = "classes/\(name).class"
        // Runtime replacements and synthetic members/methods are class files
        // beside the runtime sources, not members of a module.
        if let runtimeClasses {
            let file = replacementClass(
                name, in: runtimeClasses, feature: featureRelease(javaHome: platform.javaHome))
            if let data = try? Data(contentsOf: file) {
                classes.append(AdmittedClassBytes(
                    name: name, entry: "runtime/classes/" + name + ".class", data: data,
                    module: "runtime", jmodPath: basePath))
                continue
            }
        }
        // Explicit `--admit` may name a withheld class of java.base.
        var modules = onDemandModules(of: name)
        if modules.isEmpty { modules = ["java.base"] }
        var found: AdmittedClassBytes?
        for module in modules {
            guard let data = try platform.readClass(name, in: module) else { continue }
            found = AdmittedClassBytes(
                name: name, entry: entry, data: data,
                module: module == "java.base" ? nil : module, jmodPath: path(module))
            break
        }
        guard let found else {
            throw BuildError.io(
                "the JDK has no class \(name) in its modules or in the runtime overlay")
        }
        classes.append(found)
    }
    let jmodPath = classes.first(where: { $0.module != "runtime" })?.jmodPath ?? basePath
    return (jmodPath, classes)
}

/// Load admitted classes from the pinned OpenJDK and merge them into the
/// universe as ordinary compilable classes. Classes of `java.base` and of
/// default on-demand modules are supported, as are Spacebound's runtime
/// overlay class files. Returns nil when nothing was admitted.
func admitJDKClasses(
    platform: (any PlatformModuleProvider)?, names: [String], into universe: inout Universe,
    requireDefaultJDK: Bool = false, runtimeDir: String? = nil
) throws -> JDKAdmission? {
    if names.isEmpty {
        return nil
    }
    guard let platform else {
        throw BuildError.io("--jdk is required when --admit is set")
    }
    let home = platform.javaHome
    let release = try readJDKRelease(javaHome: home)
    if requireDefaultJDK {
        try requireDefaultBuildJDK(release)
    }
    let binaries = names.map(binaryClassName).filter { !$0.isEmpty }
    if binaries.isEmpty {
        throw BuildError.io("--admit did not name a class")
    }
    let loaded: (jmodPath: String, classes: [AdmittedClassBytes])
    do {
        loaded = try loadAdmittedJDKClasses(
            platform: platform, runtimeDirectory: runtimeDir, binaries: binaries)
    } catch let error as JmodError {
        throw BuildError.io(error.description)
    } catch let error as PlatformError {
        throw BuildError.io(error.description)
    } catch let error as BuildError {
        throw error
    } catch {
        throw BuildError.io("cannot read JDK classes: \(error)")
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
        if parsed.thisClass != item.name {
            throw BuildError.io(
                "admitted \(item.name) but \(item.entry) is \(parsed.thisClass)")
        }
        if universe.libNames.contains(parsed.thisClass) {
            throw BuildError.io(
                "admitted class \(parsed.thisClass) is already provided by --lib")
        }
        universe.app[parsed.thisClass] = parsed
        universe.all[parsed.thisClass] = parsed
        if !universe.loadOrder.contains(parsed.thisClass) {
            universe.loadOrder.append(parsed.thisClass)
        }
        provenance[parsed.thisClass] = OpenJDKClassProvenance(
            name: parsed.thisClass, entry: item.entry,
            sha256: SHA256.hex([UInt8](item.data)), size: item.data.count,
            module: item.module)
    }
    universe.hierarchy = ClassHierarchy(classes: universe.all)
    var identity = release
    identity.jmodPath = jmodPath
    identity.javaHome = home
    identity.platformSource = platform.source.rawValue
    return JDKAdmission(release: identity, provenance: provenance)
}

/// Load missing superclasses and superinterfaces of admitted JDK classes so
/// assignability can walk loaded chains (e.g. `ListN` → `List`).
func expandJDKHierarchyShells(
    platform: any PlatformModuleProvider, runtimeDirectory: String, into universe: inout Universe
) throws {
    var pending = Set<String>()
    func consider(_ name: String?) {
        guard let name, !name.isEmpty, universe.all[name] == nil,
            !universe.libNames.contains(name)
        else { return }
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
        var shells: [(data: Data, source: String)] = []
        for name in batch {
            // The runtime has classes of its own for some of the JDK's.
            let path = runtimeDirectory + "/classes/" + name + ".class"
            if let data = FileManager.default.contents(atPath: path) {
                shells.append((data, path))
                continue
            }
            do {
                if let data = try platform.readClass(name, in: "java.base") {
                    shells.append((data, "classes/\(name).class"))
                }
            } catch let error as PlatformError {
                throw BuildError.io(error.description)
            } catch let error as JmodError {
                throw BuildError.io(error.description)
            }
        }
        for shell in shells {
            let parsed: ClassFile
            do {
                parsed = withoutDeadBranches(try ClassFile.parse(shell.data, source: shell.source))
            } catch let error as ClassFileError {
                throw BuildError.io(error.description)
            }
            guard universe.all[parsed.thisClass] == nil,
                !universe.libNames.contains(parsed.thisClass)
            else { continue }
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
        javaHome: release.javaHome, jmod: release.jmodPath, classes: classes,
        platformSource: release.platformSource.isEmpty ? nil : release.platformSource)
}

func readJDKRelease(javaHome: String) throws -> JDKRelease {
    let path = URL(fileURLWithPath: javaHome).appendingPathComponent("release").path
    let text: String
    do {
        text = try String(contentsOfFile: path, encoding: .utf8)
    } catch {
        throw BuildError.io(
            "cannot read the JDK release file at \(path); default builds need JDK 21 through 27; pass --jdk <JDK 21-27>")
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

/// The major version of the JDK at `javaHome`, or 21 if it does not say.
func featureRelease(javaHome: String) -> Int {
    (try? readJDKRelease(javaHome: javaHome)).flatMap { javaMajorVersion($0.javaVersion) } ?? 21
}

/// The class file that replaces `name` for a JDK of `feature`. `jdk<release>`
/// holds what differs from that release on.
func replacementClass(_ name: String, in replacements: URL, feature: Int) -> URL {
    for release in [26, 25, 24, 22] where feature >= release {
        let newer = replacements.appendingPathComponent("jdk\(release)/\(name).class")
        if FileManager.default.fileExists(atPath: newer.path) { return newer }
    }
    return replacements.appendingPathComponent(name + ".class")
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

/// Default builds support JDK 21 through JDK 27.
let supportedDefaultBuildJDKMajors = 21...27

/// Default builds compile `java.base` from a JDK 21 through 27 whose class
/// files and runtime behavior the compiler is tested against.
func requireDefaultBuildJDK(_ release: JDKRelease) throws {
    let shown = release.javaVersion.isEmpty ? release.javaRuntimeVersion : release.javaVersion
    guard !release.javaVersion.isEmpty, let major = javaMajorVersion(release.javaVersion) else {
        let found = shown.isEmpty ? "no JAVA_VERSION" : "JAVA_VERSION=\(shown)"
        throw BuildError.io(
            "cannot read the JDK version at \(release.javaHome) (\(found) in its release file); "
                + "default builds require JDK 21 through 27; pass --jdk <JDK 21-27>")
    }
    guard supportedDefaultBuildJDKMajors.contains(major) else {
        let full = release.javaRuntimeVersion.isEmpty
            ? release.javaVersion : "\(release.javaVersion), runtime \(release.javaRuntimeVersion)"
        throw BuildError.io(
            "default builds require JDK 21 through 27, but \(release.javaHome) is JDK \(major) (\(full)); "
                + "pass --jdk <JDK 21-27> or --no-default-jdk")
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
    externalOwnerSites: Bool = true, inferReflection: Bool = false,
    inferenceClasses: Set<String>? = nil
) -> ReachabilityResult {
    var copy = classes
    return computeProgramReachability(
        entries: entries, classes: &copy, includeObjectToString: includeObjectToString,
        skipBody: skipBody, loadClass: nil, externalOwnerSites: externalOwnerSites,
        inferReflection: inferReflection, inferenceClasses: inferenceClasses, summaryStore: nil)
}

final class ReachabilityContinuation {
    var session: ReachabilitySession?
    var extendedPasses = 0
    var rejectedPasses = 0
}

func computeProgramReachability(
    entries: [MethodRef], classes: inout [String: ClassFile], includeObjectToString: Bool = true,
    skipBody: ((MethodRef, MethodInfo) -> Bool)? = nil,
    loadClass: ClassLoadHook? = nil,
    loadShell: ClassLoadHook? = nil,
    externalOwnerSites: Bool = true,
    openTexts: OpenTexts = [],
    keepsNamedConstructors: Bool = false,
    namedTextClasses: Set<String>? = nil,
    sameArchive: ((String, String) -> Bool)? = nil,
    expressions: ExpressionNames = ExpressionNames(),
    hints: [ReachabilityHint] = [], requirements: ReflectionRequirements = [:],
    inferReflection: Bool = false, inferenceClasses: Set<String>? = nil,
    findServiceProviders: @escaping () -> [String: [String]] = { [:] },
    findClasses: @escaping (_ prefix: String) -> [String] = { _ in [] },
    summaryStore: ReachabilitySummaryStore? = nil,
    verifyIncremental: Bool = false,
    continuation: ReachabilityContinuation? = nil,
    snapshot: ReachabilitySnapshot? = nil
) -> ReachabilityResult {
    guard verifyIncremental, let summaryStore, classes.count > 0 else {
        return computeProgramReachabilityCore(
            entries: entries, classes: &classes, includeObjectToString: includeObjectToString,
            skipBody: skipBody, loadClass: loadClass, loadShell: loadShell,
            externalOwnerSites: externalOwnerSites,
            openTexts: openTexts, keepsNamedConstructors: keepsNamedConstructors,
            namedTextClasses: namedTextClasses, sameArchive: sameArchive, expressions: expressions,
            hints: hints, requirements: requirements, inferReflection: inferReflection,
            inferenceClasses: inferenceClasses, findServiceProviders: findServiceProviders,
            findClasses: findClasses, summaryStore: summaryStore, continuation: continuation,
            snapshot: snapshot)
    }
    let original = classes
    let result = computeProgramReachabilityCore(
        entries: entries, classes: &classes, includeObjectToString: includeObjectToString,
        skipBody: skipBody, loadClass: loadClass, loadShell: loadShell,
            externalOwnerSites: externalOwnerSites,
        openTexts: openTexts, keepsNamedConstructors: keepsNamedConstructors,
        namedTextClasses: namedTextClasses, sameArchive: sameArchive, expressions: expressions,
        hints: hints, requirements: requirements, inferReflection: inferReflection,
        inferenceClasses: inferenceClasses, findServiceProviders: findServiceProviders,
        findClasses: findClasses, summaryStore: summaryStore, continuation: continuation,
            snapshot: snapshot)
    var freshClasses = original
    let fresh = computeProgramReachabilityCore(
        entries: entries, classes: &freshClasses, includeObjectToString: includeObjectToString,
        skipBody: skipBody, loadClass: loadClass, loadShell: loadShell,
            externalOwnerSites: externalOwnerSites,
        openTexts: openTexts, keepsNamedConstructors: keepsNamedConstructors,
        namedTextClasses: namedTextClasses, sameArchive: sameArchive, expressions: expressions,
        hints: hints, requirements: requirements, inferReflection: inferReflection,
        inferenceClasses: inferenceClasses, findServiceProviders: findServiceProviders,
        findClasses: findClasses, summaryStore: nil, continuation: nil)
    // `foundIn` only feeds diagnostic call paths and depends on traversal
    // order; continuing a session keeps the finder from the earlier pass.
    var expected = fresh
    var actual = result
    expected.foundIn = [:]
    actual.foundIn = [:]
    if expected != actual {
        let detail = reachabilityDifference(expected, actual)
        summaryStore.noteVerificationFailure(
            "reachability verification failed: incremental result differs from fresh analysis (entries=\(entries.count)): \(detail)")
    } else {
        let freshNames = Set(freshClasses.keys)
        let loadedNames = Set(classes.keys)
        if freshNames != loadedNames {
            let onlyFresh = freshNames.subtracting(loadedNames).sorted().prefix(5).joined(separator: ", ")
            let onlyIncremental = loadedNames.subtracting(freshNames).sorted().prefix(5).joined(separator: ", ")
            summaryStore.noteVerificationFailure(
                "reachability verification failed: loaded classes differ (fresh only: \(onlyFresh); incremental only: \(onlyIncremental))")
        }
    }
    summaryStore.noteVerification()
    return result
}

private func reachabilityDifference(
    _ fresh: ReachabilityResult, _ incremental: ReachabilityResult
) -> String {
    var parts: [String] = []
    func check<T: Equatable>(_ name: String, _ a: T, _ b: T) {
        if a != b { parts.append(name) }
    }
    if fresh.methods != incremental.methods {
        let onlyFresh = fresh.methods.subtracting(incremental.methods).prefix(3).map {
            "\($0.className).\($0.name)\($0.descriptor)"
        }
        let onlyIncremental = incremental.methods.subtracting(fresh.methods).prefix(3).map {
            "\($0.className).\($0.name)\($0.descriptor)"
        }
        parts.append("methods(fresh=\(fresh.methods.count),incremental=\(incremental.methods.count),onlyFresh=\(onlyFresh),onlyIncremental=\(onlyIncremental))")
    }
    if fresh.externalClasses != incremental.externalClasses {
        let onlyFresh = fresh.externalClasses.subtracting(incremental.externalClasses).prefix(3)
        let onlyIncremental = incremental.externalClasses.subtracting(fresh.externalClasses).prefix(3)
        parts.append("externalClasses(fresh=\(fresh.externalClasses.count),incremental=\(incremental.externalClasses.count),onlyFresh=\(onlyFresh),onlyIncremental=\(onlyIncremental))")
    }
    func checkSet<T: Hashable & CustomStringConvertible>(_ name: String, _ a: Set<T>, _ b: Set<T>) {
        guard a != b else { return }
        let onlyFresh = a.subtracting(b).sorted { $0.description < $1.description }.prefix(5)
        let onlyIncremental = b.subtracting(a).sorted { $0.description < $1.description }.prefix(5)
        parts.append("\(name)(fresh=\(a.count),incremental=\(b.count),onlyFresh=\(onlyFresh),onlyIncremental=\(onlyIncremental))")
    }
    checkSet("classes", fresh.classes, incremental.classes)
    checkSet("initializedClasses", fresh.initializedClasses, incremental.initializedClasses)
    checkSet("classesWithObjects", fresh.classesWithObjects, incremental.classesWithObjects)
    checkSet("externalClasses", fresh.externalClasses, incremental.externalClasses)
    check("dynamicSites", fresh.dynamicSites, incremental.dynamicSites)
    check("deadInvokes", fresh.deadInvokes, incremental.deadInvokes)
    check("findsResources", fresh.findsResources, incremental.findsResources)
    checkSet("namedClasses", fresh.namedClasses, incremental.namedClasses)
    check("namedMembers", fresh.namedMembers, incremental.namedMembers)
    checkSet("setterClasses", fresh.setterClasses, incremental.setterClasses)
    checkSet("copiedThrowables", fresh.copiedThrowables, incremental.copiedThrowables)
    check("namedPlatformInterfaces", fresh.namedPlatformInterfaces, incremental.namedPlatformInterfaces)
    check("serviceProviders", fresh.serviceProviders, incremental.serviceProviders)
    check("classesOfJDK", fresh.classesOfJDK, incremental.classesOfJDK)
    check("convertsCharsets", fresh.convertsCharsets, incremental.convertsCharsets)
    check("findsOtherCharsets", fresh.findsOtherCharsets, incremental.findsOtherCharsets)
    check("classesOfExpressions", fresh.classesOfExpressions, incremental.classesOfExpressions)
    check("makesProxies", fresh.makesProxies, incremental.makesProxies)
    check("proxiedPlatformInterfaces", fresh.proxiedPlatformInterfaces, incremental.proxiedPlatformInterfaces)
    check("readsGenerics", fresh.readsGenerics, incremental.readsGenerics)
    checkSet("platformTargets", Set(fresh.platformTargets.map { "\($0.className).\($0.name)\($0.descriptor)" }),
        Set(incremental.platformTargets.map { "\($0.className).\($0.name)\($0.descriptor)" }))
    check("reflectedExternalMethods", fresh.reflectedExternalMethods, incremental.reflectedExternalMethods)
    check("reflection", fresh.reflection, incremental.reflection)
    check("unresolvedReflection", fresh.unresolvedReflection, incremental.unresolvedReflection)
    check("makesProxies", fresh.makesProxies, incremental.makesProxies)
    checkSet("proxiedPlatformInterfaces", fresh.proxiedPlatformInterfaces, incremental.proxiedPlatformInterfaces)
    return parts.isEmpty ? "different state" : parts.joined(separator: ", ")
}

private func computeProgramReachabilityCore(
    entries: [MethodRef], classes: inout [String: ClassFile], includeObjectToString: Bool = true,
    skipBody: ((MethodRef, MethodInfo) -> Bool)? = nil,
    loadClass: ClassLoadHook? = nil,
    loadShell: ClassLoadHook? = nil,
    externalOwnerSites: Bool = true,
    openTexts: OpenTexts = [],
    keepsNamedConstructors: Bool = false,
    namedTextClasses: Set<String>? = nil,
    sameArchive: ((String, String) -> Bool)? = nil,
    expressions: ExpressionNames = ExpressionNames(),
    hints: [ReachabilityHint] = [], requirements: ReflectionRequirements = [:],
    inferReflection: Bool = false, inferenceClasses: Set<String>? = nil,
    findServiceProviders: @escaping () -> [String: [String]] = { [:] },
    findClasses: @escaping (_ prefix: String) -> [String] = { _ in [] },
    summaryStore: ReachabilitySummaryStore? = nil,
    continuation: ReachabilityContinuation? = nil,
    snapshot: ReachabilitySnapshot? = nil
) -> ReachabilityResult {
    // Only a search that a later pass of the build can continue keeps its
    // result. One that infers reflection, or that looks for a call of
    // `toString`, reads code that no comparison of two classes covers.
    let snapshot = summaryStore != nil && continuation != nil && !inferReflection && includeObjectToString
        ? snapshot : nil
    // What a later build needs to know of this search's proofs about strings.
    let read = snapshot == nil ? nil : ReadCalls()
    let search = { (classes: inout [String: ClassFile]) -> ReachabilityResult in
        computeProgramReachabilitySearch(
            entries: entries, classes: &classes, includeObjectToString: includeObjectToString,
            skipBody: skipBody, loadClass: loadClass, loadShell: loadShell,
            externalOwnerSites: externalOwnerSites, openTexts: openTexts,
            keepsNamedConstructors: keepsNamedConstructors, namedTextClasses: namedTextClasses,
            sameArchive: sameArchive, expressions: expressions, hints: hints, requirements: requirements,
            inferReflection: inferReflection, inferenceClasses: inferenceClasses,
            findServiceProviders: findServiceProviders, findClasses: findClasses,
            summaryStore: summaryStore, continuation: continuation, read: read)
    }
    guard let snapshot, let summaryStore else { return search(&classes) }
    let providers = findServiceProviders()
    var given = [
        String(includeObjectToString), String(externalOwnerSites), String(openTexts.rawValue),
        String(keepsNamedConstructors), String(describing: namedTextClasses?.sorted()),
        String(sameArchive != nil), String(describing: inferenceClasses?.sorted()),
    ]
    given += ["entries"] + entries.map { "\($0.className) \($0.name) \($0.descriptor)" }
    given += ["expressions"] + expressions.methods.sorted() + ["fields"] + expressions.fields.sorted()
        + ["types"] + expressions.types.sorted()
    given += ["hints"] + hints.map { String(describing: $0) }
    given += ["requirements"] + requirements.map { "\($0.key) \($0.value.map { "\($0)" }.sorted())" }.sorted()
    given += ["providers"] + providers.keys.sorted().flatMap { [$0] + providers[$0]! }
    // The classes that the build made have no identity among the inputs.
    given += ["classes"] + classes.keys.sorted().map { name in
        CallClass.contains(name) ? "\(name) \(classes[name]?.sourceDigest ?? "-")" : name
    }
    let key = cacheKey(parts: given)
    let reused = snapshot.reuse(
        key: key, classes: &classes, loadClass: loadClass, loadShell: loadShell, store: summaryStore
    ) { all, dead in
        ReachabilitySession(
            entries: entries, classes: all, includeObjectToString: includeObjectToString,
            skipBody: skipBody, deadInvokes: dead, loadClass: loadClass, loadShell: loadShell,
            externalOwnerSites: externalOwnerSites,
            keepsNamedConstructors: keepsNamedConstructors, namedTextClasses: namedTextClasses,
            sameArchive: sameArchive, expressions: expressions, hints: hints, requirements: requirements,
            inferReflection: inferReflection, inferenceClasses: inferenceClasses,
            stopsAt: endsProgram(caller:owner:member:), hasRuntimeBody: hasRuntimeBody,
            findServiceProviders: findServiceProviders, findClasses: findClasses)
    }
    if let reused {
        // A later search starts over: there is no session of this one.
        continuation?.session = nil
        return reused
    }
    let before = Set(classes.keys)
    let result = search(&classes)
    snapshot.record(
        key: key, result: result, added: classes.keys.filter { !before.contains($0) },
        searched: continuation?.session?.searchedArgumentKeys ?? [], read: read?.callees ?? [],
        usesThreadPool: continuation?.session?.scansForThreadPool ?? false)
    return result
}

private func computeProgramReachabilitySearch(
    entries: [MethodRef], classes: inout [String: ClassFile], includeObjectToString: Bool,
    skipBody: ((MethodRef, MethodInfo) -> Bool)?,
    loadClass: ClassLoadHook?, loadShell: ClassLoadHook?,
    externalOwnerSites: Bool, openTexts: OpenTexts, keepsNamedConstructors: Bool,
    namedTextClasses: Set<String>?, sameArchive: ((String, String) -> Bool)?,
    expressions: ExpressionNames, hints: [ReachabilityHint], requirements: ReflectionRequirements,
    inferReflection: Bool, inferenceClasses: Set<String>?,
    findServiceProviders: @escaping () -> [String: [String]],
    findClasses: @escaping (_ prefix: String) -> [String],
    summaryStore: ReachabilitySummaryStore?, continuation: ReachabilityContinuation?, read: ReadCalls?
) -> ReachabilityResult {
    // The formatter loads on demand. Its body tells which calls can go, before
    // the first pass loads what they need.
    let formatCache = summaryStore?.formatCache ?? FormatCollectionCache()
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
            skipBody: skipBody, deadInvokes: dead, loadClass: loadClass, loadShell: loadShell,
            externalOwnerSites: externalOwnerSites,
            keepsNamedConstructors: keepsNamedConstructors, namedTextClasses: namedTextClasses,
            sameArchive: sameArchive, expressions: expressions, hints: hints, requirements: requirements,
            inferReflection: inferReflection, inferenceClasses: inferenceClasses,
            stopsAt: endsProgram(caller:owner:member:), hasRuntimeBody: hasRuntimeBody,
            findServiceProviders: findServiceProviders, findClasses: findClasses,
            summaryStore: summaryStore)
    }

    var continuedSession: ReachabilitySession?
    let newConfigKey = reachabilitySummaryConfigKey(
        keepsNamedConstructors: keepsNamedConstructors, externalOwnerSites: externalOwnerSites,
        inferReflection: inferReflection, namedTextClasses: namedTextClasses,
        inferenceClasses: inferenceClasses)
    if let candidate = continuation?.session {
        if candidate.extend(
            entries: entries, expressions: expressions, classes: classes,
            includeObjectToString: includeObjectToString, hints: hints,
            requirements: requirements, configKey: newConfigKey)
        {
            continuedSession = candidate
            continuation?.extendedPasses += 1
            classes = candidate.loadedClasses
        } else {
            continuation?.session = nil
            continuation?.rejectedPasses += 1
        }
    }
    if continuedSession == nil && formats.isEmpty && patterns.isEmpty {
        let session = makeSession(classes: classes, dead: [], includeToString: includeObjectToString)
        let result = session.run(deadInvokes: [], includeObjectToString: includeObjectToString)!
        classes = session.loadedClasses
        continuation?.session = session
        return result
    }
    var session: ReachabilitySession
    var dead: Set<DeadInvoke>
    var includeToString = includeObjectToString
    if let continued = continuedSession {
        session = continued
        dead = formats.isEmpty && patterns.isEmpty ? [] : continued.currentDeadInvokes
    } else {
        dead = formats.union(patterns)
        session = makeSession(classes: classes, dead: dead, includeToString: includeToString)
    }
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
        let formatStarted = Date()
        var next = Set<DeadInvoke>()
        if !formats.isEmpty {
            if !reachesFormatPrint(reachability.methods) {
                next.formUnion(formats)
            } else if case .suppress(let arms) = formatSuppression(
                methods: reachability.methods, classes: classes, entries: Set(entries),
                cache: formatCache, read: read)
            {
                next.formUnion(arms)
            }
        }
        if !patterns.isEmpty {
            if !reachesPattern(reachability.methods) {
                next.formUnion(patterns)
            } else if case .suppress(let parts) = patternSuppression(
                methods: reachability.methods, classes: classes, entries: Set(entries), read: read)
            {
                next.formUnion(parts)
            }
        }
        summaryStore?.formatSeconds += Date().timeIntervalSince(formatStarted)
        if next == dead {
            continuation?.session = session
            return reachability
        }
        dead = next
    }
    let finalSession = makeSession(classes: classes, dead: [], includeToString: true)
    let result = finalSession.run(deadInvokes: [], includeObjectToString: true)!
    classes = finalSession.loadedClasses
    continuation?.session = finalSession
    return result
}

/// The modules of the JDK, with errors as the build reports them.
func openJDKPlatform(javaHome: String, source: PlatformSource) throws -> any PlatformModuleProvider {
    let home = URL(fileURLWithPath: javaHome).resolvingSymlinksInPath().path
    do {
        return try openPlatform(javaHome: home, source: source)
    } catch let error as PlatformError {
        throw BuildError.io(error.description)
    } catch let error as JmodError {
        throw BuildError.io(error.description)
    }
}

/// What the classes of a JDK are identified by in a cache key: the source
/// asked for, and the digest of each file that either source reads. The files
/// are large: `digests` reads one again only if it may have changed.
func platformKeyParts(javaHome: String, source: PlatformSource, digests: DigestCache? = nil) -> [String] {
    let digests = digests ?? DigestCache(cacheDir: nil, key: [])
    var parts = ["platform", source.rawValue]
    let jmods = javaHome + "/jmods"
    let modules = ((try? FileManager.default.contentsOfDirectory(atPath: jmods)) ?? []).sorted()
    let data = jdkDataFiles.map(\.path).filter { !$0.hasPrefix("classes/") && $0 != packageVersionsFile }
    let files = ["release", "bin/java", "lib/modules"] + data + modules.map { "jmods/\($0)" }
    let contents = try? parallelMap(items: files, width: ProcessInfo.processInfo.activeProcessorCount) {
        digests.digest(of: javaHome + "/" + $0) ?? ""
    }
    for (file, digest) in zip(files, contents ?? files.map { _ in "" }) {
        parts += [file, digest]
    }
    return parts
}

/// A JDK of one kind of system has classes that call that system. Apple's
/// systems share theirs.
func requireMatchingSystem(_ release: JDKRelease, target: String) throws {
    let jdkIsLinux = release.osName == "Linux"
    let jdkIsApple = release.osName == "Darwin"
    let targetIsLinux = target.contains("-linux")
    let targetIsApple = target.contains("-apple-")
    if jdkIsApple && targetIsLinux || jdkIsLinux && targetIsApple {
        throw BuildError.io(
            "the JDK at \(release.javaHome) is for \(release.osName), and the target is \(target); "
                + "pass --jdk with a JDK for the target's system")
    }
}
