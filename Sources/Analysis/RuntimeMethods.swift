import ClassFile

/// The runtime has some classes of the JDK in C, without all of their methods.
/// The others are Java methods of `<class>Methods`, whose sources are in
/// `runtime/java`. They are static, and take the object first.
private let runtimeClasses: Set<String> = [
    "java/lang/Byte", "java/lang/CharSequence", "java/lang/Character", "java/lang/Class", "java/lang/Double",
    "java/lang/Enum", "java/lang/Float", "java/lang/Integer", "java/lang/Long", "java/lang/Module",
    "java/lang/Runtime", "java/lang/Short", "java/lang/StrictMath", "java/lang/String", "java/lang/System",
    "java/lang/Thread", "java/lang/Throwable", "java/lang/invoke/MethodHandles$Lookup", "java/util/Locale", "java/util/Optional",
    "java/util/regex/MatchResult", "java/util/regex/Matcher", "java/util/regex/Pattern",
    "jdk/internal/access/JavaLangAccess", "jdk/internal/loader/BootLoader",
]

/// Methods of the JDK's own classes that ones of `<class>Methods` replace.
private let replacedMethods: [String: Set<String>] = [
    "java/io/Console": ["instantiateConsole"],
    "java/security/AccessController": ["doPrivileged"],
    "java/time/chrono/HijrahChronology": ["readConfigProperties"],
    "jdk/internal/access/SharedSecrets": ["ensureClassInitialized"],
    "sun/reflect/misc/MethodUtil": ["invoke"],
]

public func isReplacedMethod(owner: String, name: String) -> Bool {
    replacedMethods[owner]?.contains(name) == true
}

/// The methods that can stand in for a call of `owner`, by their class. The
/// caller asks whether it declares one.
public func addedMethod(caller: String, owner: String, name: String, descriptor: String, isStatic: Bool) -> MethodRef? {
    let isBuilder = owner == "java/lang/StringBuilder" || owner == "java/lang/StringBuffer"
    let type = isBuilder ? "java/lang/CharSequence" : owner
    guard runtimeClasses.contains(type) || isReplacedMethod(owner: owner, name: name), name != "<init>" else { return nil }
    let added = type + "Methods"
    // That class passes the call on to objects of other classes.
    if caller == added, type == "java/util/regex/MatchResult" { return nil }
    return MethodRef(
        className: added, name: name, descriptor: isStatic ? descriptor : "(L\(type);" + descriptor.dropFirst())
}

/// The class that has the static fields of `owner` which the runtime does not.
/// The caller asks whether it declares one.
public func addedFields(owner: String) -> String? {
    runtimeClasses.contains(owner) ? owner + "Methods" : nil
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
