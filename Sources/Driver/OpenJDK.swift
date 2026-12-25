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

/// Outer names of `java.desktop` classes loaded the same way as
/// `onDemandJDKClasses`. Bean property editors need no other part of it.
let onDemandDesktopClasses: Set<String> = [
    "java/beans/BeanDescriptor",
    "java/beans/BeanInfo",
    "java/beans/FeatureDescriptor",
    "java/beans/IntrospectionException",
    "java/beans/Introspector",
    "java/beans/JavaBean",
    "java/beans/MethodRef",
    "java/beans/NameGenerator",
    "java/beans/PropertyChangeEvent",
    "java/beans/PropertyChangeListener",
    "java/beans/PropertyDescriptor",
    "java/beans/PropertyEditor",
    "java/beans/PropertyEditorSupport",
    "java/beans/SimpleBeanInfo",
    "java/beans/Transient",
    "javax/swing/SwingContainer",
]

/// Outer names of OpenJDK classes that a default build loads, with their
/// nested classes, when reachable code first names one. Unlike the slice
/// above they cost nothing in a program that does not use them.
let onDemandJDKClasses: Set<String> = [
    "java/io/BufferedInputStream",
    "java/io/BufferedOutputStream",
    "java/io/BufferedReader",
    "java/io/BufferedWriter",
    "java/io/ByteArrayInputStream",
    "java/io/ByteArrayOutputStream",
    "java/io/CharArrayReader",
    "java/io/CharArrayWriter",
    "java/io/CharConversionException",
    "java/io/Closeable",
    "java/io/DataInput",
    "java/io/DataInputStream",
    "java/io/DataOutput",
    "java/io/DataOutputStream",
    "java/io/EOFException",
    "java/io/FileCleanable",
    "java/io/FileDescriptor",
    "java/io/FileInputStream",
    "java/io/FileNotFoundException",
    "java/io/FileOutputStream",
    "java/io/FileReader",
    "java/io/FileWriter",
    "java/io/FilterInputStream",
    "java/io/FilterOutputStream",
    "java/io/Flushable",
    "java/io/InputStream",
    "java/io/InputStreamReader",
    "java/io/OutputStream",
    "java/io/OutputStreamWriter",
    "java/io/PrintWriter",
    "java/io/PushbackInputStream",
    "java/io/Reader",
    "java/io/SequenceInputStream",
    "java/io/StringReader",
    "java/io/StringWriter",
    "java/io/SyncFailedException",
    "java/io/UTFDataFormatException",
    "java/io/UncheckedIOException",
    "java/io/Writer",
    "java/lang/IllegalCallerException",
    "java/lang/IllegalMonitorStateException",
    "java/lang/IncompatibleClassChangeError",
    "java/lang/NoSuchFieldException",
    "java/lang/SecurityException",
    "java/lang/ThreadLocal",
    "java/lang/annotation/Annotation",
    "java/lang/annotation/Documented",
    "java/lang/annotation/ElementType",
    "java/lang/annotation/Inherited",
    "java/lang/annotation/Repeatable",
    "java/lang/annotation/Retention",
    "java/lang/annotation/RetentionPolicy",
    "java/lang/annotation/Target",
    "java/lang/ref/FinalReference",
    "java/lang/ref/PhantomReference",
    "java/lang/ref/ReferenceQueue",
    "java/lang/ref/SoftReference",
    "java/lang/ref/WeakReference",
    "java/lang/reflect/AnnotatedElement",
    "java/lang/reflect/GenericArrayType",
    "java/lang/reflect/GenericDeclaration",
    "java/lang/reflect/InvocationHandler",
    "java/lang/reflect/Member",
    "java/lang/reflect/TypeVariable",
    "java/lang/reflect/UndeclaredThrowableException",
    "java/lang/reflect/WildcardType",
    "java/net/MalformedURLException",
    "java/net/URI",
    "java/net/URISyntaxException",
    "java/net/URL",
    "java/net/URLDecoder",
    "java/net/URLStreamHandler",
    "java/net/URLStreamHandlerFactory",
    "java/nio/Buffer",
    "java/nio/BufferMismatch",
    "java/nio/BufferOverflowException",
    "java/nio/BufferUnderflowException",
    "java/nio/ByteBuffer",
    "java/nio/ByteOrder",
    "java/nio/CharBuffer",
    "java/nio/HeapByteBuffer",
    "java/nio/HeapByteBufferR",
    "java/nio/HeapCharBuffer",
    "java/nio/HeapCharBufferR",
    "java/nio/InvalidMarkException",
    "java/nio/ReadOnlyBufferException",
    "java/nio/StringCharBuffer",
    "java/nio/channels/Channel",
    "java/nio/channels/ReadableByteChannel",
    "java/nio/channels/WritableByteChannel",
    "java/nio/charset/CharacterCodingException",
    "java/nio/charset/Charset",
    "java/nio/charset/CharsetDecoder",
    "java/nio/charset/CharsetEncoder",
    "java/nio/charset/CoderMalfunctionError",
    "java/nio/charset/CoderResult",
    "java/nio/charset/CodingErrorAction",
    "java/nio/charset/IllegalCharsetNameException",
    "java/nio/charset/MalformedInputException",
    "java/nio/charset/StandardCharsets",
    "java/nio/charset/UnmappableCharacterException",
    "java/nio/charset/UnsupportedCharsetException",
    "java/nio/charset/spi/CharsetProvider",
    "java/util/AbstractList",
    "java/util/AbstractMap",
    "java/util/AbstractQueue",
    "java/util/AbstractSequentialList",
    "java/util/ArrayDeque",
    "java/util/ArrayList",
    "java/util/Arrays",
    "java/util/Collections",
    "java/util/ComparableTimSort",
    "java/util/Comparator",
    "java/util/Comparators",
    "java/util/Deque",
    "java/util/Dictionary",
    "java/util/DuplicateFormatFlagsException",
    "java/util/Enumeration",
    "java/util/EventListener",
    "java/util/EventObject",
    "java/util/FormatFlagsConversionMismatchException",
    "java/util/Formattable",
    "java/util/FormattableFlags",
    "java/util/Formatter",
    "java/util/FormatterClosedException",
    "java/util/HashMap",
    "java/util/Hashtable",
    "java/util/HexFormat",
    "java/util/IdentityHashMap",
    "java/util/IllegalFormatArgumentIndexException",
    "java/util/IllegalFormatCodePointException",
    "java/util/IllegalFormatConversionException",
    "java/util/IllegalFormatException",
    "java/util/IllegalFormatFlagsException",
    "java/util/IllegalFormatPrecisionException",
    "java/util/IllegalFormatWidthException",
    "java/util/ImmutableCollections",
    "java/util/InvalidPropertiesFormatException",
    "java/util/LinkedHashMap",
    "java/util/LinkedList",
    "java/util/MissingFormatArgumentException",
    "java/util/MissingFormatWidthException",
    "java/util/NavigableMap",
    "java/util/NavigableSet",
    "java/util/Properties",
    "java/util/Queue",
    "java/util/SortedMap",
    "java/util/SortedSet",
    "java/util/Spliterator",
    "java/util/Spliterators",
    "java/util/StringJoiner",
    "java/util/TimSort",
    "java/util/TreeMap",
    "java/util/TreeSet",
    "java/util/UnknownFormatConversionException",
    "java/util/UnknownFormatFlagsException",
    "java/util/WeakHashMap",
    "java/util/concurrent/ConcurrentHashMap",
    "java/util/concurrent/ConcurrentMap",
    "java/util/concurrent/CopyOnWriteArrayList",
    "java/util/concurrent/CopyOnWriteArraySet",
    "java/util/concurrent/CountDownLatch",
    "java/util/concurrent/Helpers",
    "java/util/concurrent/TimeUnit",
    "java/util/concurrent/locks/AbstractOwnableSynchronizer",
    "java/util/concurrent/locks/AbstractQueuedSynchronizer",
    "java/util/concurrent/locks/Condition",
    "java/util/concurrent/locks/Lock",
    "java/util/concurrent/locks/LockSupport",
    "java/util/concurrent/locks/ReentrantLock",
    "java/util/function/BiFunction",
    "java/util/function/Function",
    "java/util/function/ToDoubleFunction",
    "java/util/function/ToIntFunction",
    "java/util/function/ToLongFunction",
    "jdk/internal/math/DoubleConsts",
    "jdk/internal/math/DoubleToDecimal",
    "jdk/internal/math/FDBigInteger",
    "jdk/internal/math/FloatConsts",
    "jdk/internal/math/FloatToDecimal",
    "jdk/internal/math/FloatingDecimal",
    "jdk/internal/math/FormattedFPDecimal",
    "jdk/internal/math/MathUtils",
    "jdk/internal/misc/InternalLock",
    "jdk/internal/util/Preconditions",
    "sun/net/util/IPAddressUtil",
    "sun/net/www/ParseUtil",
    "sun/net/www/protocol/file/Handler",
    "sun/net/www/protocol/jar/Handler",
    "sun/nio/cs/HistoricallyNamedCharset",
    "sun/nio/cs/ISO_8859_1",
    "sun/nio/cs/StandardCharsets",
    "sun/nio/cs/StreamDecoder",
    "sun/nio/cs/StreamEncoder",
    "sun/nio/cs/Surrogate",
    "sun/nio/cs/ThreadLocalCoders",
    "sun/nio/cs/US_ASCII",
    "sun/nio/cs/UTF_16",
    "sun/nio/cs/UTF_16BE",
    "sun/nio/cs/UTF_16LE",
    "sun/nio/cs/UTF_8",
    "sun/nio/cs/Unicode",
    "sun/nio/cs/UnicodeDecoder",
    "sun/nio/cs/UnicodeEncoder",
    "sun/util/PreHashedMap",
]

/// Loads `onDemandJDKClasses` from a JDK. The jmod is indexed at the first
/// request, so builds that never ask do not pay for it.
final class OnDemandJDKCatalog: @unchecked Sendable {
    private let javaHome: String
    private let lock = NSLock()
    private var indexes: [String: JmodClassIndex] = [:]
    private var cache: [String: ClassFile] = [:]

    init(javaHome: String) {
        self.javaHome = javaHome
    }

    func load(binary name: String) throws -> ClassFile? {
        let outer = String(name.prefix { $0 != "$" })
        let module: String
        if onDemandJDKClasses.contains(outer) {
            module = "java.base"
        } else if onDemandDesktopClasses.contains(outer) {
            module = "java.desktop"
        } else {
            return nil
        }
        return try lock.withLock {
            if let cached = cache[name] { return cached }
            let index = try indexes[module] ?? JmodClassIndex(javaHome: javaHome, module: module)
            indexes[module] = index
            guard let item = try index.read(name) else { return nil }
            let parsed = try ClassFile.parse(item.data, source: item.entry)
            cache[name] = parsed
            return parsed
        }
    }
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
func admitJDKClasses(javaHome: String?, names: [String], into universe: inout Universe) throws -> JDKAdmission? {
    if names.isEmpty {
        return nil
    }
    guard let javaHome, !javaHome.isEmpty else {
        throw BuildError.io("spacebound: --jdk is required when --admit is set")
    }
    let home = URL(fileURLWithPath: javaHome).resolvingSymlinksInPath().path
    let release = try readJDKRelease(javaHome: home)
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
            parsed = try ClassFile.parse(item.data, source: item.entry)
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
func expandJDKHierarchyShells(javaHome: String, into universe: inout Universe) throws {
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
        var fetched: [JmodClassBytes]? = nil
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
        let loaded = fetched ?? []
        for item in loaded {
            let parsed: ClassFile
            do {
                parsed = try ClassFile.parse(item.data, source: item.entry)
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
        throw BuildError.io("spacebound: --jdk has no release file at \(path)")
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
        javaRuntimeVersion: field("JAVA_RUNTIME_VERSION"), javaVersion: field("JAVA_VERSION"),
        osArch: field("OS_ARCH"), osName: field("OS_NAME"), source: field("SOURCE"),
        javaHome: javaHome, jmodPath: "")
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

/// Reachability that drops `FormatSpecifier` arms a constant format string
/// never takes. Starts from every optional arm so a format string inside a
/// dead arm cannot force that arm back on. A non-constant format string
/// clears the set and matches an unspecialized closure. `includeObjectToString`
/// still turns on when the closure calls `Object.toString` or `valueOf`.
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
    externalOwnerSites: Bool = true
) -> ReachabilityResult {
    let maximum = maximumFormatSuppression(classes: classes)
    if maximum.isEmpty {
        return computeReachability(
            entries: entries, classes: &classes, includeObjectToString: includeObjectToString,
            skipBody: skipBody, loadClass: loadClass, externalOwnerSites: externalOwnerSites)
    }
    var dead = maximum
    var includeToString = includeObjectToString
    for _ in 0 ..< 8 {
        let reachability = computeReachability(
            entries: entries, classes: &classes, includeObjectToString: includeToString,
            skipBody: skipBody, deadInvokes: dead, loadClass: loadClass,
            externalOwnerSites: externalOwnerSites)
        if !includeToString && closureNeedsObjectToString(reachability.methods, classes: classes) {
            includeToString = true
            continue
        }
        switch formatSuppression(methods: reachability.methods, classes: classes) {
        case .unknown:
            if dead.isEmpty { return reachability }
            dead = []
        case .suppress(let next):
            if next == dead { return reachability }
            dead = next
        }
    }
    return computeReachability(
        entries: entries, classes: &classes, includeObjectToString: true,
        skipBody: skipBody, loadClass: loadClass, externalOwnerSites: externalOwnerSites)
}
