import ClassFile

/// The runtime has some classes of the JDK in C, without all of their methods.
/// The others are Java methods of `<class>Methods`, whose sources are in
/// `runtime/java`. They are static, and take the object first.
private let runtimeClasses: Set<String> = [
    "java/lang/Byte", "java/lang/CharSequence", "java/lang/Character", "java/lang/Double", "java/lang/Enum",
    "java/lang/Float", "java/lang/Integer", "java/lang/Long", "java/lang/Short", "java/lang/StrictMath",
    "java/lang/String", "java/util/Optional", "java/util/regex/MatchResult", "java/util/regex/Matcher",
    "java/util/regex/Pattern",
]

/// The methods that can stand in for a call of `owner`, by their class. The
/// caller asks whether it declares one.
public func addedMethod(caller: String, owner: String, name: String, descriptor: String, isStatic: Bool) -> MethodRef? {
    let isBuilder = owner == "java/lang/StringBuilder" || owner == "java/lang/StringBuffer"
    let type = isBuilder ? "java/lang/CharSequence" : owner
    guard runtimeClasses.contains(type), name != "<init>" else { return nil }
    let added = type + "Methods"
    // That class passes the call on to objects of other classes.
    if caller == added, type == "java/util/regex/MatchResult" { return nil }
    return MethodRef(
        className: added, name: name, descriptor: isStatic ? descriptor : "(L\(type);" + descriptor.dropFirst())
}

/// The number of a thread that `ConcurrentHashMap` and the adders spread their
/// counters with. The runtime has it, so they need no `ThreadLocalRandom`.
public func isThreadProbe(caller: String, owner: String, name: String) -> Bool {
    guard owner == "java/util/concurrent/ThreadLocalRandom" else { return false }
    return ["getProbe", "localInit", "advanceProbe", "nextSecondarySeed", "eraseThreadLocals"].contains(name)
        || caller == "java/util/concurrent/atomic/Striped64" && name == "current"
}

/// The class whose method this is, for the stack trace.
public func addedMethodOwner(_ className: String) -> String? {
    guard className.hasSuffix("Methods") else { return nil }
    let owner = String(className.dropLast("Methods".count))
    return runtimeClasses.contains(owner) ? owner : nil
}
