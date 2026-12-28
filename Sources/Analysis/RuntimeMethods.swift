import ClassFile

/// The runtime has some classes of the JDK in C, without all of their methods.
/// The others are Java methods of `<class>Methods`, whose sources are in
/// `runtime/java`. They are static, and take the object first.
private let runtimeClasses: Set<String> = [
    "java/lang/Boolean", "java/lang/Byte", "java/lang/CharSequence", "java/lang/Character", "java/lang/Class", "java/lang/Double",
    "java/lang/Enum", "java/lang/Float", "java/lang/Integer", "java/lang/Long", "java/lang/Module", "java/lang/NumberFormatException",
    "java/lang/Runtime", "java/lang/Short", "java/lang/String", "java/lang/System",
    "java/lang/Thread", "java/lang/Throwable", "java/lang/reflect/AccessibleObject", "java/lang/reflect/AnnotatedElement",
    "java/lang/reflect/Array", "java/lang/reflect/Constructor", "java/lang/reflect/Executable", "java/lang/reflect/Field",
    "java/lang/reflect/Member", "java/lang/reflect/Method",
    "java/lang/reflect/Parameter", "java/lang/reflect/Proxy", "java/lang/reflect/RecordComponent", "java/util/Optional",
    "java/util/regex/MatchResult", "java/util/regex/Matcher", "java/util/regex/Pattern",
    "jdk/internal/access/JavaLangAccess", "jdk/internal/access/JavaLangRefAccess", "jdk/internal/loader/BootLoader",
]

/// The methods of `Class` that look for members.
let memberQueries: Set<String> = [
    "getConstructor", "getConstructors", "getDeclaredConstructor", "getDeclaredConstructors", "getDeclaredField",
    "getDeclaredFields", "getDeclaredMethod", "getDeclaredMethods", "getField", "getFields", "getMethod", "getMethods",
]

/// Whether this class can ask one of the classes that the runtime has in C for
/// its members. In the JDK, those that describe beans do, for `Integer.TYPE`
/// for example.
func asksAnyClassForMembers(_ caller: String) -> Bool {
    !isPlatformClassName(caller) || ["com/sun/jmx/", "java/beans/", "com/sun/beans/"].contains(where: caller.hasPrefix)
}

/// The classes that the runtime has in C, and whose members reflection lists
/// from the class file of the JDK. See `MemberClass`.
public let classesWithMembers: [String] = [
    "java/lang/AbstractStringBuilder", "java/lang/Appendable", "java/lang/AutoCloseable", "java/lang/Boolean",
    "java/lang/Byte", "java/lang/CharSequence", "java/lang/Character", "java/lang/Class", "java/lang/Cloneable",
    "java/lang/Comparable", "java/lang/Double", "java/lang/Enum", "java/lang/Float", "java/lang/Integer",
    "java/lang/Iterable", "java/lang/Long", "java/lang/Module", "java/lang/ModuleLayer", "java/lang/Number",
    "java/lang/Runnable", "java/lang/Runtime", "java/lang/Short", "java/lang/StackTraceElement", "java/lang/String",
    "java/lang/StringBuffer", "java/lang/StringBuilder", "java/lang/System", "java/lang/Thread", "java/lang/Void",
    "java/lang/constant/Constable", "java/lang/constant/ConstantDesc", "java/lang/invoke/TypeDescriptor$OfField",
    "java/lang/reflect/AccessibleObject", "java/lang/reflect/AnnotatedElement", "java/lang/reflect/Array",
    "java/lang/reflect/Constructor", "java/lang/reflect/Executable", "java/lang/reflect/Field",
    "java/lang/reflect/GenericDeclaration", "java/lang/reflect/Member", "java/lang/reflect/Method",
    "java/lang/reflect/Parameter", "java/lang/reflect/Proxy", "java/lang/reflect/RecordComponent",
    "java/util/Optional", "java/util/regex/MatchResult", "java/util/regex/Matcher", "java/util/regex/Pattern",
]

/// What a call of `invokeExact` or `invoke` becomes. The class is in
/// `runtime/java`.
public let methodHandleLink = MethodRef(
    className: "java/lang/invoke/MethodHandle", name: "link",
    descriptor:
        "(Ljava/lang/invoke/MethodHandle;[Ljava/lang/Object;Ljava/lang/String;Ljava/lang/Class;Z)Ljava/lang/Object;")

/// Calls the method that it is given, as `invokespecial` does.
public let exactCallMethod = MethodRef(
    className: "java/lang/reflect/MethodMethods", name: "invokeExactly",
    descriptor: "(Ljava/lang/reflect/Method;Ljava/lang/Object;[Ljava/lang/Object;)Ljava/lang/Object;")

/// Hands the references that the collector cleared to their queues, or has a
/// thread do so when `name` is a method that waits for one.
public func referenceHandler(for name: String) -> MethodRef {
    MethodRef(
        className: "java/lang/ref/ReferenceMethods", name: name == "remove" ? "handlePending" : "processPending",
        descriptor: name == "remove" ? "()V" : "()Z")
}

/// Methods of the JDK's own classes that ones of `<class>Methods` replace.
private let replacedMethods: [String: Set<String>] = [
    "com/sun/crypto/provider/CounterMode": ["implCrypt"],
    "java/io/Console": ["instantiateConsole"],
    "java/lang/ClassLoader": [
        "definePackage", "getDefinedPackage", "getDefinedPackages", "packages", "preDefineClass",
        "getNamedPackage", "checkPackageAccess", "defineClassSourceLocation", "postDefineClass", "checkCerts",
        "setSigners", "isRegisteredAsParallelCapable", "initSystemClassLoader", "checkClassLoaderPermission",
        "setDefaultAssertionStatus", "setPackageAssertionStatus", "setClassAssertionStatus", "clearAssertionStatus",
        "desiredAssertionStatus", "defineClass1", "defineClass2", "defineClass0", "initializeJavaAssertionMaps",
        "retrieveDirectives",
    ],
    "java/lang/ModuleLayer": [
        "findLoader", "findModule", "modules", "parents", "toString", "empty",
        "defineModulesWithOneLoader", "defineModulesWithManyLoaders", "defineModules",
    ],
    "java/lang/ThreadBuilders": ["newVirtualThread"],
    "java/lang/module/Configuration": ["findModule"],
    "java/lang/module/ModuleReference": ["location"],
    "java/lang/module/ResolvedModule": ["configuration", "reference"],
    "java/net/NetworkInterface": ["getAll", "getByIndex0", "getByInetAddress0", "getByName0"],
    "java/lang/ProcessHandleImpl$Info": ["info0"],
    "java/lang/SecurityManager": ["addNonExportedPackages", "getClassContext"],
    "java/security/AccessController": ["doPrivileged", "doPrivilegedWithCombiner", "getProtectionDomain"],
    "java/net/URL": ["checkSpecifyHandler"],
    "java/nio/channels/spi/AbstractInterruptibleChannel": ["blockedOn"],
    "java/text/DecimalFormatSymbols": ["getAvailableLocales"],
    "java/text/NumberFormat": ["getAvailableLocales"],
    "java/time/chrono/HijrahChronology": ["readConfigProperties"],
    "java/util/Currency": ["getDisplayName"],
    "java/util/Locale": ["getDisplayString", "initDefault"],
    "java/util/ServiceLoader": ["findStaticProviderMethod", "inExplicitModule"],
    "jdk/internal/access/SharedSecrets": ["ensureClassInitialized"],
    "jdk/internal/misc/TerminatingThreadLocal": ["register"],
    "sun/management/MemoryImpl": ["getMemoryManagers0", "getMemoryPools0", "getMemoryUsage0", "setVerboseGC"],
    "sun/management/MemoryManagerImpl": ["getMemoryPools0"],
    "sun/management/MemoryPoolImpl": [
        "getCollectionUsage0", "getMemoryManagers0", "getPeakUsage0", "getUsage0", "resetPeakUsage0",
        "setCollectionThreshold0", "setPoolCollectionSensor", "setPoolUsageSensor", "setUsageThreshold0",
    ],
    "com/sun/management/internal/Flag": [
        "getAllFlagNames", "getFlags", "getInternalFlagCount", "initialize", "setBooleanValue", "setDoubleValue",
        "setLongValue", "setStringValue",
    ],
    "com/sun/management/internal/HotSpotDiagnostic": ["dumpHeap0", "dumpThreads"],
    "com/sun/management/internal/DiagnosticCommandImpl": [
        "executeDiagnosticCommand", "getDiagnosticCommandInfo", "getDiagnosticCommands", "setNotificationEnabled",
    ],
    "sun/management/GarbageCollectorImpl": ["getCollectionTime"],
    "javax/crypto/JceSecurity": ["getCodeBase", "getVerificationResult", "setupJurisdictionPolicies"],
    "sun/management/ThreadImpl": [
        "dumpThreads0", "findDeadlockedThreads0", "findMonitorDeadlockedThreads0", "getThreadInfo1",
        "getThreadAllocatedMemory0", "getThreadAllocatedMemory1", "getTotalThreadAllocatedMemory",
        "setThreadAllocatedMemoryEnabled0", "getThreadTotalCpuTime0", "getThreadTotalCpuTime1", "getThreadUserCpuTime0", "getThreadUserCpuTime1", "getThreads",
        "resetContentionTimes0", "setThreadContentionMonitoringEnabled0", "setThreadCpuTimeEnabled0",
    ],
    "sun/management/ClassLoadingImpl": ["setVerboseClass"],
    "sun/management/VMManagementImpl": [
        "isCurrentThreadCpuTimeSupported", "isObjectMonitorUsageSupported", "isOtherThreadCpuTimeSupported",
        "isSynchronizerUsageSupported",
    ],
    "sun/reflect/annotation/TypeAnnotationParser": ["parseAllTypeAnnotations", "parseTypeAnnotations"],
    "sun/reflect/misc/MethodUtil": ["invoke"],
]

public func isReplacedMethod(owner: String, name: String) -> Bool {
    replacedMethods[owner]?.contains(name) == true
}

/// Whether the runtime has a class of the JDK in C, with or without replacing
/// some of its methods. It is present even when no class file is loaded.
public func isRuntimeJDKClass(_ name: String) -> Bool {
    let outer = String(name.prefix { $0 != "$" })
    return runtimeClasses.contains(name) || runtimeClasses.contains(outer) || replacedMethods[outer] != nil
}

/// The methods that can stand in for a call of `owner`, by their class. The
/// caller asks whether it declares one.
public func addedMethod(caller: String, owner: String, name: String, descriptor: String, isStatic: Bool) -> MethodRef? {
    let isBuilder = owner == "java/lang/StringBuilder" || owner == "java/lang/StringBuffer"
    let type = isBuilder ? "java/lang/CharSequence" : owner
    guard runtimeClasses.contains(type) || isReplacedMethod(owner: owner, name: name), name != "<init>" else { return nil }
    let added = type + "Methods"
    // That class passes the call on to objects of other classes.
    if caller == added,
        ["java/lang/reflect/AnnotatedElement", "java/lang/reflect/Member", "java/util/regex/MatchResult"].contains(type)
    { return nil }
    return MethodRef(
        className: added, name: name, descriptor: isStatic ? descriptor : "(L\(type);" + descriptor.dropFirst())
}

/// The class that has the static fields of `owner` which the runtime does not.
/// The caller asks whether it declares one.
public func addedFields(owner: String) -> String? {
    switch owner {
    case "java/lang/System": "java/lang/StandardInput"
    case "javax/crypto/JceSecurity": owner + "Methods"
    default: runtimeClasses.contains(owner) ? owner + "Methods" : nil
    }
}

/// The number of a thread that `ConcurrentHashMap` and the adders spread their
/// counters with. The runtime has it, so they need no `ThreadLocalRandom`.
public func isThreadProbe(caller: String, owner: String, name: String) -> Bool {
    guard owner == "java/util/concurrent/ThreadLocalRandom" else { return false }
    return ["getProbe", "localInit", "advanceProbe", "nextSecondarySeed", "eraseThreadLocals"].contains(name)
        || caller == "java/util/concurrent/atomic/Striped64" && name == "current"
}

/// The formats of numbers and the calendars of a locale are in the runtime,
/// so these classes need no adapter.
public func isLocaleAdapterCall(caller: String, owner: String) -> Bool {
    [
        "java/text/DecimalFormat", "java/text/DecimalFormatSymbols", "java/text/NumberFormat", "java/util/Calendar",
        "java/util/Formatter$FormatSpecifier", "java/util/Scanner",
        "sun/util/locale/provider/NumberFormatProviderImpl",
    ].contains(caller)
        && [
            "sun/util/locale/provider/LocaleProviderAdapter", "sun/util/locale/provider/LocaleResources",
            "sun/util/locale/provider/LocaleServiceProviderPool",
        ].contains(owner)
}

/// The class whose method this is, for the stack trace.
public func addedMethodOwner(_ className: String) -> String? {
    guard className.hasSuffix("Methods") else { return nil }
    let owner = String(className.dropLast("Methods".count))
    return runtimeClasses.contains(owner) || replacedMethods[owner] != nil ? owner : nil
}
