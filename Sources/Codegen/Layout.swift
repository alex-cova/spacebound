import Foundation
import ClassFile
import Analysis

// MARK: - Unsafe

let unsafeOwner = "jdk/internal/misc/Unsafe"

let lockSupportOwner = "java/util/concurrent/locks/LockSupport"

/// Runtime function for a `LockSupport` method. A blocker object, always
/// the first of two arguments, is only for thread dumps and is dropped.
func lockSupportFunction(name: String, descriptor: String) -> String? {
    switch (name, descriptor) {
    case ("park", "()V"), ("park", "(Ljava/lang/Object;)V"): return "spacebound_park"
    case ("parkNanos", "(J)V"), ("parkNanos", "(Ljava/lang/Object;J)V"):
        return "spacebound_park_nanos"
    case ("parkUntil", "(J)V"), ("parkUntil", "(Ljava/lang/Object;J)V"):
        return "spacebound_park_until"
    case ("unpark", "(Ljava/lang/Thread;)V"): return "spacebound_unpark"
    case ("getBlocker", "(Ljava/lang/Thread;)Ljava/lang/Object;"): return "spacebound_get_blocker"
    case ("setCurrentBlocker", "(Ljava/lang/Object;)V"): return "spacebound_set_blocker"
    case ("getThreadId", "(Ljava/lang/Thread;)J"): return "spacebound_thread_id"
    default: return nil
    }
}

/// The test tree bins use to order keys: the class of a key that implements
/// `Comparable` of itself, else null. The JDK reads generic signatures for
/// it; here each module registers its self-comparable class.
func isComparableClassFor(owner: String, name: String, descriptor: String) -> Bool {
    name == "comparableClassFor" && descriptor == "(Ljava/lang/Object;)Ljava/lang/Class;"
        && (owner == "java/util/HashMap" || owner == "java/util/concurrent/ConcurrentHashMap")
}

/// True when the class file declares `implements Comparable<ThisClass>`.
func implementsComparableOfItself(_ classFile: ClassFile) -> Bool {
    guard classFile.interfaces.contains("java/lang/Comparable") else { return false }
    return classSignature(classFile)?.contains("Ljava/lang/Comparable<L\(classFile.thisClass);>;") == true
}

func classSignature(_ classFile: ClassFile) -> String? {
    guard let attribute = classFile.attributes.first(where: { $0.name == "Signature" }) else { return nil }
    let bytes = [UInt8](attribute.data)
    guard bytes.count == 2 else { return nil }
    return try? classFile.pool.utf8(
        at: Int(bytes[0]) << 8 | Int(bytes[1]), source: classFile.thisClass)
}

/// Parts of `java.beans` that run in the runtime.
enum BeanHook {
    case returnType, parameterTypes, findMethod, packageAccessible
}

func beanHook(owner: String, name: String) -> BeanHook? {
    switch (owner, name) {
    case ("java/beans/FeatureDescriptor", "getReturnType"): return .returnType
    case ("java/beans/FeatureDescriptor", "getParameterTypes"): return .parameterTypes
    case ("java/beans/Introspector", "findMethod"): return .findMethod
    case ("sun/reflect/misc/ReflectUtil", "isPackageAccessible"): return .packageAccessible
    default: return nil
    }
}

/// Initializers that only read a system property no native image can be
/// given. Their body only stores the `false` the JVM computes without it.
///
/// `Reference` also belongs here: past its assertion flag it only sets up the
/// thread that enqueues cleared references, which the queue does itself. So
/// does `Introspector`: it registers itself for `getBeanInfo`, which does not
/// compile.
func isDefaultedInitializer(owner: String, name: String) -> Bool {
    name == "<clinit>"
        && [
            "java/util/Arrays$LegacyMergeSort", referenceOwner, "java/beans/Introspector",
            "jdk/internal/misc/ExtendedMapMode", "java/math/BigInteger$RecursiveOp",
        ].contains(owner)
}

let referenceOwner = "java/lang/ref/Reference"

/// The native methods of `Reference`, compiled to plain field accesses.
func isReferenceNative(owner: String, name: String) -> Bool {
    (owner == referenceOwner || owner == "java/lang/ref/PhantomReference")
        && ["get0", "clear0", "refersTo0"].contains(name)
}

/// Methods that must first see the references the collector cleared.
func drainsClearedReferences(owner: String, name: String) -> Bool {
    owner == "java/lang/ref/ReferenceQueue" && (name == "poll" || name == "remove")
        || owner == referenceOwner && name == "isEnqueued"
}

/// True for JDK methods that have a body in the class file but run as a
/// runtime hook, so nothing their body names is needed.
public func isHookedJDKBody(owner: String, name: String, descriptor: String) -> Bool {
    // A program that has the class runs all of it.
    if owner == localeOwner { return isReplacedMethod(owner: owner, name: name) }
    // The deserialization action only looks up the synthetic
    // `$deserializeLambda$` method of the capturing class. Its body is a
    // reflection hook, and treating that name as a searched method would root
    // every `$deserializeLambda$` method in the application.
    if owner == "java/lang/invoke/SerializedLambda$1" && name == "run" { return true }
    return isComparableClassFor(owner: owner, name: name, descriptor: descriptor)
        || isThrowableBody(owner: owner, name: name, descriptor: descriptor)
        || beanHook(owner: owner, name: name) != nil
        || runtimeFunction(owner: owner, name: name, descriptor: descriptor, isStatic: true) != nil
        || isDefaultedInitializer(owner: owner, name: name)
        || fixedAnswer(owner: owner, name: name) != nil || isStreamNoOp(owner: owner, name: name)
        || (owner == formatterOwner || owner == formatSpecifierOwner)
            && isUnimplementedFormat(name: name, descriptor: descriptor)
        || isUnimplementedTimeCall(owner: owner, name: name) || isReplacedMethod(owner: owner, name: name)
        || isUnimplementedNetworkCall(owner: owner, name: name)
        || isNameOnlyClass(owner) || isModuleProviderCall(caller: owner, owner: owner, name: name)
        || isWorkerWithPermissions(owner: owner, name: name)
        || owner == classLoader && isUnimplementedLoaderCall(caller: "", owner: owner, name: name)
        || (owner == lockSupportOwner || owner == "java/util/concurrent/ThreadLocalRandom")
            && isIntrinsic(owner: owner, name: name, descriptor: descriptor, isStatic: true)
        || unsafeOperation(owner: owner, name: name, descriptor: descriptor) != nil
}

/// The `Unsafe` operations that compile to memory accesses or constants. A
/// type is the first letter of its descriptor. Fields and elements have the
/// sizes of the JVM, so an operation works on any address that the JDK
/// computes. An address outside the heap is an offset from no object.
/// The rest of `Unsafe` is the JDK's own code on top of these, or a function
/// of the runtime; see `unsafeFunction`.
enum UnsafeOperation: Equatable {
    /// Offset of the field that a class and a name select.
    case fieldOffset
    /// Offset of element 0, or the element size, of an array class.
    case arrayBase, arrayScale
    case load(MemoryType, plain: Bool)
    case store(MemoryType, plain: Bool)
    case compareAndSet(MemoryType)
    /// Like `compareAndSet`, but answers the value it found.
    case compareAndExchange(MemoryType)
    /// Atomic read-modify-write with an LLVM `atomicrmw` operator.
    case update(MemoryType, op: String)
    case fence
    case park

    /// Whether it reads or writes the memory at an object and an offset.
    var isAccess: Bool {
        switch self {
        case .fieldOffset, .arrayBase, .arrayScale, .fence, .park: return false
        case .load, .store, .compareAndSet, .compareAndExchange, .update: return true
        }
    }
}

func unsafeOperation(owner: String, name: String, descriptor: String) -> UnsafeOperation? {
    if owner == scopedMemoryAccess {
        // Buffers use it with the session of the memory segment that they
        // show. There are no segments, so there is none to check.
        guard descriptor.hasPrefix(memorySession) else { return nil }
        switch unsafeOperation(
            owner: unsafeOwner, name: name, descriptor: "(" + descriptor.dropFirst(memorySession.count))
        {
        case let operation? where operation.isAccess: return operation
        default: return nil
        }
    }
    guard owner == unsafeOwner else { return nil }
    switch (name, descriptor) {
    case ("objectFieldOffset", "(Ljava/lang/Class;Ljava/lang/String;)J"): return .fieldOffset
    case ("arrayBaseOffset", "(Ljava/lang/Class;)I"): return .arrayBase
    case ("arrayIndexScale", "(Ljava/lang/Class;)I"): return .arrayScale
    case ("fullFence", "()V"): return .fence
    case ("park", "(ZJ)V"): return .park
    default: break
    }
    for (suffix, d) in unsafeTypes where name.contains(suffix) {
        let type = MemoryType(d)
        let load = "(Ljava/lang/Object;J)\(d)"
        let store = "(Ljava/lang/Object;J\(d))V"
        let update = "(Ljava/lang/Object;J\(d))\(d)"
        // The JDK compares a boolean as a byte and a floating-point number by
        // its bits, and adds to those in a loop.
        let isAtomic = !["Z", "F", "D"].contains(d)
        let isNumber = isAtomic && d.count == 1
        switch (name, descriptor) {
        case ("get\(suffix)", load): return .load(type, plain: true)
        case ("get\(suffix)Volatile", load), ("get\(suffix)Acquire", load),
            ("get\(suffix)Opaque", load):
            return .load(type, plain: false)
        case ("put\(suffix)", store): return .store(type, plain: true)
        case ("put\(suffix)Volatile", store), ("put\(suffix)Release", store),
            ("put\(suffix)Opaque", store):
            return .store(type, plain: false)
        case ("compareAndSet\(suffix)", "(Ljava/lang/Object;J\(d)\(d))Z") where isAtomic,
            ("weakCompareAndSet\(suffix)", "(Ljava/lang/Object;J\(d)\(d))Z") where isAtomic,
            ("weakCompareAndSet\(suffix)Plain", "(Ljava/lang/Object;J\(d)\(d))Z") where isAtomic,
            ("weakCompareAndSet\(suffix)Acquire", "(Ljava/lang/Object;J\(d)\(d))Z") where isAtomic,
            ("weakCompareAndSet\(suffix)Release", "(Ljava/lang/Object;J\(d)\(d))Z") where isAtomic:
            return .compareAndSet(type)
        case ("compareAndExchange\(suffix)", "(Ljava/lang/Object;J\(d)\(d))\(d)") where isAtomic,
            ("compareAndExchange\(suffix)Acquire", "(Ljava/lang/Object;J\(d)\(d))\(d)") where isAtomic,
            ("compareAndExchange\(suffix)Release", "(Ljava/lang/Object;J\(d)\(d))\(d)") where isAtomic:
            return .compareAndExchange(type)
        case ("getAndSet\(suffix)", update) where isAtomic: return .update(type, op: "xchg")
        case ("getAndAdd\(suffix)", update) where isNumber: return .update(type, op: "add")
        case ("getAndBitwiseAnd\(suffix)", update) where isNumber: return .update(type, op: "and")
        case ("getAndBitwiseOr\(suffix)", update) where isNumber: return .update(type, op: "or")
        case ("getAndBitwiseXor\(suffix)", update) where isNumber: return .update(type, op: "xor")
        default: continue
        }
    }
    return nil
}

private let memorySession = "(Ljdk/internal/foreign/MemorySessionImpl;"

private let unsafeTypes = [
    ("Boolean", "Z"), ("Byte", "B"), ("Short", "S"), ("Char", "C"), ("Int", "I"), ("Long", "J"), ("Float", "F"),
    ("Double", "D"), ("Reference", "Ljava/lang/Object;"),
]

/// The native methods of `Unsafe` that the runtime has.
func unsafeFunction(name: String, descriptor: String) -> String? {
    switch (name, descriptor) {
    case ("allocateMemory0", _): return "spacebound_unsafe_allocate"
    case ("reallocateMemory0", _): return "spacebound_unsafe_reallocate"
    case ("freeMemory0", _): return "spacebound_unsafe_free"
    case ("setMemory0", _): return "spacebound_unsafe_set_memory"
    case ("copyMemory0", _): return "spacebound_unsafe_copy_memory"
    // The initializers of `NativeBuffers` and `sun.nio.ch.Util` do not run, so
    // they call these without an object; see `ignoresReceiver`.
    case ("copyMemory", "(Ljava/lang/Object;JLjava/lang/Object;JJ)V"): return "spacebound_unsafe_copy_memory"
    case ("putByte", "(JB)V"): return "spacebound_unsafe_put_byte"
    case ("getByte", "(J)B"): return "spacebound_unsafe_get_byte"
    case ("setMemory", "(JJB)V"): return "spacebound_unsafe_set_bytes"
    case ("copySwapMemory0", _): return "spacebound_unsafe_copy_swapped"
    case ("pageSize", "()I"): return "spacebound_unsafe_page_size"
    case ("objectFieldOffset0", _), ("staticFieldOffset0", _): return "spacebound_unsafe_field_offset"
    case ("objectFieldOffset1", _): return "spacebound_unsafe_named_field_offset0"
    case ("arrayBaseOffset0", _): return "spacebound_unsafe_array_base_offset0"
    case ("arrayIndexScale0", _): return "spacebound_unsafe_array_scale0"
    case ("getUncompressedObject", _): return "spacebound_unsafe_get_uncompressed_object"
    case ("defineClass0", _): return "spacebound_unsafe_define_class"
    case ("writeback0", _): return "spacebound_unsafe_writeback"
    case ("writebackPreSync0", _), ("writebackPostSync0", _): return "spacebound_unsafe_writeback_sync"
    case ("staticFieldBase0", _): return "spacebound_unsafe_static_base"
    case ("shouldBeInitialized0", _): return "spacebound_unsafe_should_be_initialized"
    case ("ensureClassInitialized0", _): return "spacebound_unsafe_initialize"
    case ("allocateInstance", _): return "spacebound_unsafe_allocate_instance"
    case ("throwException", _): return "spacebound_unsafe_throw"
    case ("unpark", _): return "spacebound_unsafe_unpark"
    case ("getLoadAverage0", _): return "spacebound_unsafe_load_average"
    default: return nil
    }
}

// MARK: - Intrinsic table
//
// JDK methods the runtime implements itself (VM or platform services).
// Ordinary JDK bytecode is compiled when a class is admitted from a pinned
// OpenJDK; anything else that resolves outside loaded code fails the build
// with a no-implementation diagnostic.

/// The box classes the runtime owns in C.
func isRuntimeBox(_ name: String) -> Bool {
    switch name {
    case "java/lang/Byte", "java/lang/Short", "java/lang/Character", "java/lang/Integer",
        "java/lang/Long", "java/lang/Float", "java/lang/Double":
        return true
    default:
        return false
    }
}

/// The constructors that `emitBoxConstructor` fills directly.
func isBoxConstructor(owner: String, name: String, descriptor: String) -> Bool {
    guard isRuntimeBox(owner), name == "<init>" else { return false }
    switch owner {
    case "java/lang/Byte", "java/lang/Short", "java/lang/Integer":
        return descriptor == "(B)V" || descriptor == "(S)V" || descriptor == "(I)V"
            || descriptor == "(Ljava/lang/String;)V"
    case "java/lang/Character":
        return descriptor == "(C)V"
    case "java/lang/Long":
        return descriptor == "(J)V" || descriptor == "(Ljava/lang/String;)V"
    case "java/lang/Float":
        return descriptor == "(F)V" || descriptor == "(D)V" || descriptor == "(Ljava/lang/String;)V"
    case "java/lang/Double":
        return descriptor == "(D)V" || descriptor == "(Ljava/lang/String;)V"
    default:
        return false
    }
}

private let javaMath: Set<String> = [
    "cbrt", "asin", "acos", "atan", "atan2", "sinh", "cosh", "tanh", "hypot", "IEEEremainder", "toRadians", "toDegrees",
]
private let strictMath: Set<String> = ["sin", "cos", "tan", "exp", "log", "log10", "pow"]

private func isJavaMath(owner: String, name: String) -> Bool {
    owner == "java/lang/StrictMath" ? javaMath.contains(name) || strictMath.contains(name)
        : owner == "java/lang/Math" && javaMath.contains(name)
}

/// True for calls codegen implements directly (build skips its
/// no-implementation check, reachability need not follow it).
public func isIntrinsic(
    owner: String, name: String, descriptor: String, isStatic: Bool, isLoaded: Bool = false
) -> Bool {
    // The runtime has a small version of these, for builds without the classes.
    if isLoaded,
        isRuntimeSocket(owner) || owner == printStreamClass || owner == loggingLevelOwner || owner == localeOwner
            || owner == unsafeOwner && name == "getUnsafe" || owner == "org/apache/commons/logging/Log" || owner == "org/apache/commons/logging/LogFactory"
    { return false }
    // Runtime-owned constructors that allocate and fill memory directly.
    if !isStatic, owner == "java/lang/Object", name == "<init>", descriptor == "()V" { return true }
    if !isStatic, isBoxConstructor(owner: owner, name: name, descriptor: descriptor) { return true }
    if !isStatic, owner == "java/lang/reflect/InvocationTargetException", name == "<init>",
        descriptor == "(Ljava/lang/Throwable;Ljava/lang/String;)V" { return true }
    if isLoaded, owner == "java/util/Arrays", name == "copyOfRange" || name == "compare" { return false }
    // println family on System.out.
    if !isStatic, owner == "java/io/PrintStream", name == "println" {
        return descriptor == "()V" || descriptor == "(I)V" || descriptor == "(J)V"
            || descriptor == "(F)V" || descriptor == "(D)V"
            || descriptor == "(Z)V" || descriptor == "(C)V"
            || descriptor == "(Ljava/lang/String;)V" || descriptor == "(Ljava/lang/Object;)V"
            || descriptor == "([C)V"
    }
    if !isStatic, owner == "java/io/PrintStream", name == "print" {
        return descriptor == "(I)V" || descriptor == "(J)V"
            || descriptor == "(F)V" || descriptor == "(D)V"
            || descriptor == "(Z)V" || descriptor == "(C)V"
            || descriptor == "(Ljava/lang/String;)V" || descriptor == "(Ljava/lang/Object;)V"
            || descriptor == "([C)V"
    }
    if !isStatic, owner == "java/io/PrintStream", name == "println", descriptor == "([C)V" {
        return true
    }
    if !isStatic, owner == "java/io/PrintStream", name == "flush", descriptor == "()V" {
        return true
    }
    // String methods with runtime implementations.
    if !isStatic, owner == "java/lang/String" {
        switch (name, descriptor) {
        case ("length", "()I"), ("charAt", "(I)C"), ("concat", "(Ljava/lang/String;)Ljava/lang/String;"),
            ("equals", "(Ljava/lang/Object;)Z"), ("isEmpty", "()Z"),
            ("isBlank", "()Z"), ("hashCode", "()I"), ("toString", "()Ljava/lang/String;"),
            ("indexOf", "(I)I"), ("indexOf", "(II)I"),
            ("indexOf", "(Ljava/lang/String;)I"), ("indexOf", "(Ljava/lang/String;I)I"),
            ("lastIndexOf", "(Ljava/lang/String;)I"),
            ("lastIndexOf", "(I)I"), ("lastIndexOf", "(II)I"),
            ("substring", "(I)Ljava/lang/String;"), ("substring", "(II)Ljava/lang/String;"),
            ("toCharArray", "()[C"),
            ("repeat", "(I)Ljava/lang/String;"),
            ("startsWith", "(Ljava/lang/String;)Z"), ("startsWith", "(Ljava/lang/String;I)Z"),
            ("endsWith", "(Ljava/lang/String;)Z"),
            ("contains", "(Ljava/lang/CharSequence;)Z"),
            ("compareTo", "(Ljava/lang/String;)I"),
            ("equalsIgnoreCase", "(Ljava/lang/String;)Z"),
            ("compareToIgnoreCase", "(Ljava/lang/String;)I"),
            ("trim", "()Ljava/lang/String;"), ("strip", "()Ljava/lang/String;"),
            ("toLowerCase", "()Ljava/lang/String;"), ("toUpperCase", "()Ljava/lang/String;"),
            ("replace", "(CC)Ljava/lang/String;"),
            ("replace", "(Ljava/lang/CharSequence;Ljava/lang/CharSequence;)Ljava/lang/String;"),
            ("split", "(Ljava/lang/String;)[Ljava/lang/String;"),
            ("split", "(Ljava/lang/String;I)[Ljava/lang/String;"),
            ("getBytes", "()[B"),
            ("contentEquals", "(Ljava/lang/CharSequence;)Z"),
            ("regionMatches", "(ILjava/lang/String;II)Z"),
            ("regionMatches", "(ZILjava/lang/String;II)Z"),
            ("indent", "(I)Ljava/lang/String;"),
            ("stripLeading", "()Ljava/lang/String;"), ("stripTrailing", "()Ljava/lang/String;"),
            ("codePointAt", "(I)I"),
            ("codePointBefore", "(I)I"),
            ("codePointCount", "(II)I"),
            ("offsetByCodePoints", "(II)I"),
            ("intern", "()Ljava/lang/String;"),
            ("matches", "(Ljava/lang/String;)Z"),
            ("replaceAll", "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"),
            ("replaceFirst", "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"),
            ("getBytes", "(Ljava/lang/String;)[B"),
            ("getBytes", "(Ljava/nio/charset/Charset;)[B"),
            ("stripIndent", "()Ljava/lang/String;"),
            ("translateEscapes", "()Ljava/lang/String;"),
            ("transform", "(Ljava/util/function/Function;)Ljava/lang/Object;"),
            ("<init>", "([BB)V"), ("<init>", "([C)V"), ("<init>", "([CII)V"),
            ("<init>", "()V"), ("<init>", "(Ljava/lang/String;)V"),
            ("<init>", "(Ljava/lang/StringBuilder;)V"), ("<init>", "(Ljava/lang/StringBuffer;)V"),
            ("<init>", "([B)V"), ("<init>", "([BI)V"), ("<init>", "([BII)V"), ("<init>", "([BIII)V"), ("<init>", "([III)V"), ("<init>", "([BLjava/lang/String;)V"),
            ("<init>", "([BIILjava/lang/String;)V"), ("<init>", "([BLjava/nio/charset/Charset;)V"),
            ("<init>", "([BIILjava/nio/charset/Charset;)V"),
            ("toLowerCase", "(Ljava/util/Locale;)Ljava/lang/String;"),
            ("toUpperCase", "(Ljava/util/Locale;)Ljava/lang/String;"),
            ("getChars", "(II[CI)V"),
            ("subSequence", "(II)Ljava/lang/CharSequence;"),
            ("lastIndexOf", "(Ljava/lang/String;I)I"),
            ("indexOf", "(Ljava/lang/String;II)I"),
            ("indexOf", "(III)I"),
            ("splitWithDelimiters", "(Ljava/lang/String;I)[Ljava/lang/String;"),
            ("contentEquals", "(Ljava/lang/StringBuffer;)Z"):
            return true
        default: break
        }
    }
    if isStatic, owner == "java/lang/String", name == "join",
        descriptor == "(Ljava/lang/CharSequence;[Ljava/lang/CharSequence;)Ljava/lang/String;" {
        return true
    }
    if isStringFormat(owner: owner, name: name) { return true }
    if isStatic, owner == "java/util/Arrays" {
        switch (name, descriptor) {
        case ("toString", "([I)Ljava/lang/String;"), ("toString", "([J)Ljava/lang/String;"),
            ("toString", "([Z)Ljava/lang/String;"), ("toString", "([B)Ljava/lang/String;"),
            ("toString", "([S)Ljava/lang/String;"), ("toString", "([C)Ljava/lang/String;"),
            ("toString", "([Ljava/lang/Object;)Ljava/lang/String;"),
            ("equals", "([I[I)Z"), ("equals", "([Ljava/lang/Object;[Ljava/lang/Object;)Z"),
            ("equals", "([J[J)Z"), ("equals", "([B[B)Z"), ("equals", "([S[S)Z"),
            ("equals", "([C[C)Z"), ("equals", "([Z[Z)Z"), ("equals", "([F[F)Z"),
            ("copyOf", "([II)[I"), ("copyOf", "([Ljava/lang/Object;I)[Ljava/lang/Object;"),
            ("copyOfRange", "([III)[I"),
            ("fill", "([II)V"), ("sort", "([I)V"), ("sort", "([J)V"),
            ("equals", "([D[D)Z"), ("toString", "([D)Ljava/lang/String;"),
            ("toString", "([F)Ljava/lang/String;"),
            ("binarySearch", "([II)I"),
            ("hashCode", "([I)I"), ("hashCode", "([J)I"), ("hashCode", "([B)I"),
            ("hashCode", "([S)I"), ("hashCode", "([C)I"), ("hashCode", "([Z)I"),
            ("hashCode", "([F)I"), ("hashCode", "([D)I"),
            ("hashCode", "([Ljava/lang/Object;)I"),
            ("sort", "([B)V"),
            ("binarySearch", "([JJ)I"),
            ("compare", "([I[I)I"), ("compare", "([J[J)I"), ("compare", "([B[B)I"),
            ("compare", "([S[S)I"), ("compare", "([C[C)I"), ("compare", "([Z[Z)I"),
            ("compare", "([F[F)I"), ("compare", "([D[D)I"),
            ("mismatch", "([I[I)I"), ("mismatch", "([J[J)I"), ("mismatch", "([B[B)I"),
            ("mismatch", "([S[S)I"), ("mismatch", "([C[C)I"), ("mismatch", "([Z[Z)I"),
            ("mismatch", "([F[F)I"), ("mismatch", "([D[D)I"),
            ("fill", "([IIII)V"),
            ("deepEquals", "([Ljava/lang/Object;[Ljava/lang/Object;)Z"),
            ("deepHashCode", "([Ljava/lang/Object;)I"),
            ("deepToString", "([Ljava/lang/Object;)Ljava/lang/String;"),
            ("sort", "([S)V"), ("sort", "([C)V"), ("sort", "([F)V"), ("sort", "([D)V"),
            ("sort", "([Ljava/lang/Object;)V"),
            ("binarySearch", "([SS)I"), ("binarySearch", "([CC)I"),
            ("binarySearch", "([FF)I"), ("binarySearch", "([DD)I"),
            ("binarySearch", "([Ljava/lang/Object;Ljava/lang/Object;)I"),
            ("copyOf", "([BI)[B"), ("copyOf", "([SI)[S"), ("copyOf", "([JI)[J"),
            ("copyOf", "([CI)[C"), ("copyOf", "([FI)[F"), ("copyOf", "([DI)[D"),
            ("copyOf", "([ZI)[Z"),
            ("copyOfRange", "([BII)[B"), ("copyOfRange", "([JII)[J"),
            ("copyOfRange", "([SII)[S"), ("copyOfRange", "([CII)[C"),
            ("copyOfRange", "([FII)[F"), ("copyOfRange", "([DII)[D"),
            ("copyOfRange", "([ZII)[Z"),
            ("copyOfRange", "([Ljava/lang/Object;II)[Ljava/lang/Object;"),
            ("fill", "([BB)V"), ("fill", "([SS)V"), ("fill", "([CC)V"),
            ("fill", "([JJ)V"), ("fill", "([FF)V"), ("fill", "([DD)V"),
            ("fill", "([ZZ)V"),
            ("fill", "([Ljava/lang/Object;Ljava/lang/Object;)V"),
            ("sort", "([III)V"),
            ("equals", "([III[III)Z"):
            return true
        default: break
        }
    }
    if isStatic, owner == "java/lang/String", name == "valueOf" {
        return descriptor == "(I)Ljava/lang/String;" || descriptor == "(J)Ljava/lang/String;"
            || descriptor == "(F)Ljava/lang/String;" || descriptor == "(D)Ljava/lang/String;"
            || descriptor == "(Z)Ljava/lang/String;" || descriptor == "(C)Ljava/lang/String;"
            || descriptor == "(Ljava/lang/Object;)Ljava/lang/String;"
            || descriptor == "([C)Ljava/lang/String;"
            || descriptor == "([CII)Ljava/lang/String;"
    }
    if isStatic, owner == "java/lang/String", name == "copyValueOf",
        descriptor == "([C)Ljava/lang/String;" || descriptor == "([CII)Ljava/lang/String;"
    {
        return true
    }
    if isStatic, owner == "java/lang/Enum", name == "valueOf",
        descriptor == "(Ljava/lang/Class;Ljava/lang/String;)Ljava/lang/Enum;"
    {
        return true
    }
    if !isStatic, owner == "java/lang/Boolean", name == "booleanValue", descriptor == "()Z" {
        return true
    }
    if isStatic, owner == "java/lang/Boolean", name == "valueOf",
        descriptor == "(Z)Ljava/lang/Boolean;"
            || descriptor == "(Ljava/lang/String;)Ljava/lang/Boolean;"
    {
        return true
    }
    if !isStatic, owner == loggingLevelOwner {
        switch (name, descriptor) {
        case ("intValue", "()I"), ("getName", "()Ljava/lang/String;"), ("toString", "()Ljava/lang/String;"):
            return true
        default:
            break
        }
    }
    // Spring calls commons-logging all over. Without the library among the
    // inputs, nothing is logged.
    if !isStatic, owner == "org/apache/commons/logging/Log" {
        switch (name, descriptor) {
        case ("isDebugEnabled", "()Z"), ("isInfoEnabled", "()Z"),
            ("isWarnEnabled", "()Z"), ("isErrorEnabled", "()Z"),
            ("isFatalEnabled", "()Z"), ("isTraceEnabled", "()Z"),
            ("debug", "(Ljava/lang/Object;)V"),
            ("debug", "(Ljava/lang/Object;Ljava/lang/Throwable;)V"),
            ("info", "(Ljava/lang/Object;)V"),
            ("info", "(Ljava/lang/Object;Ljava/lang/Throwable;)V"),
            ("warn", "(Ljava/lang/Object;)V"),
            ("warn", "(Ljava/lang/Object;Ljava/lang/Throwable;)V"),
            ("error", "(Ljava/lang/Object;)V"),
            ("error", "(Ljava/lang/Object;Ljava/lang/Throwable;)V"),
            ("fatal", "(Ljava/lang/Object;)V"),
            ("fatal", "(Ljava/lang/Object;Ljava/lang/Throwable;)V"),
            ("trace", "(Ljava/lang/Object;)V"),
            ("trace", "(Ljava/lang/Object;Ljava/lang/Throwable;)V"):
            return true
        default:
            break
        }
    }
    if isStatic, owner == "org/apache/commons/logging/LogFactory" {
        if name == "getLog",
            descriptor == "(Ljava/lang/Class;)Lorg/apache/commons/logging/Log;"
                || descriptor == "(Ljava/lang/String;)Lorg/apache/commons/logging/Log;" {
            return true
        }
    }
    // JDK String stores a byte[] plus a coder. Spacebound strings are length-prefixed
    // bytes, so this factory is a representation hook, not compiled bytecode.
    if isStatic, owner == "java/lang/String", name == "newStringWithLatin1Bytes",
        descriptor == "([B)Ljava/lang/String;" {
        return true
    }
    if owner == stringBufferClass {
        return isStringBufferIntrinsic(name: name, descriptor: descriptor, isStatic: isStatic)
    }
    // StringBuilder: allocated and driven by the runtime.
    if owner == "java/lang/StringBuilder" {
        if !isStatic, name == "<init>" {
            return descriptor == "()V" || descriptor == "(Ljava/lang/String;)V"
                || descriptor == "(I)V" || descriptor == "(Ljava/lang/CharSequence;)V"
        }
        if !isStatic, name == "append" {
            return descriptor == "(Ljava/lang/String;)Ljava/lang/StringBuilder;"
                || descriptor == "(I)Ljava/lang/StringBuilder;"
                || descriptor == "(J)Ljava/lang/StringBuilder;"
                || descriptor == "(F)Ljava/lang/StringBuilder;"
                || descriptor == "(D)Ljava/lang/StringBuilder;"
                || descriptor == "(Z)Ljava/lang/StringBuilder;"
                || descriptor == "(C)Ljava/lang/StringBuilder;"
                || descriptor == "(Ljava/lang/Object;)Ljava/lang/StringBuilder;"
                || descriptor == "(Ljava/lang/CharSequence;)Ljava/lang/StringBuilder;"
                || descriptor == "(Ljava/lang/StringBuffer;)Ljava/lang/StringBuilder;"
                || descriptor == "(Ljava/lang/CharSequence;)Ljava/lang/Appendable;"
                || descriptor == "([C)Ljava/lang/StringBuilder;"
                || descriptor == "([CII)Ljava/lang/StringBuilder;"
                || descriptor == "(Ljava/lang/CharSequence;II)Ljava/lang/StringBuilder;"
        }
        if !isStatic, name == "toString", descriptor == "()Ljava/lang/String;" {
            return true
        }
        if !isStatic, name == "length", descriptor == "()I" { return true }
        if !isStatic, name == "setLength", descriptor == "(I)V" { return true }
        if !isStatic, name == "charAt", descriptor == "(I)C" { return true }
        if !isStatic, name == "setCharAt", descriptor == "(IC)V" { return true }
        if !isStatic, name == "repeat", descriptor == "(II)Ljava/lang/StringBuilder;" { return true }
        if !isStatic, name == "insert", descriptor == "(ILjava/lang/String;)Ljava/lang/StringBuilder;" { return true }
        if !isStatic, name == "insert", descriptor == "(IC)Ljava/lang/StringBuilder;" { return true }
        if !isStatic, name == "appendCodePoint", descriptor == "(I)Ljava/lang/StringBuilder;" { return true }
        if !isStatic, name == "deleteCharAt", descriptor == "(I)Ljava/lang/StringBuilder;" { return true }
        if !isStatic, name == "reverse", descriptor == "()Ljava/lang/StringBuilder;" { return true }
        if !isStatic, name == "substring",
            descriptor == "(I)Ljava/lang/String;" || descriptor == "(II)Ljava/lang/String;" {
            return true
        }
        if !isStatic, name == "indexOf", descriptor == "(Ljava/lang/String;)I" { return true }
        if !isStatic, name == "delete", descriptor == "(II)Ljava/lang/StringBuilder;" { return true }
        if !isStatic, name == "replace",
            descriptor == "(IILjava/lang/String;)Ljava/lang/StringBuilder;" {
            return true
        }
        if !isStatic, name == "insert", descriptor == "(II)Ljava/lang/StringBuilder;" { return true }
        if !isStatic, name == "capacity", descriptor == "()I" { return true }
        if !isStatic, name == "lastIndexOf", descriptor == "(Ljava/lang/String;)I" { return true }
        if !isStatic, name == "indexOf", descriptor == "(Ljava/lang/String;I)I" { return true }
        if !isStatic, name == "compareTo",
            descriptor == "(Ljava/lang/StringBuilder;)I" || descriptor == "(Ljava/lang/Object;)I" {
            return true
        }
        if !isStatic, name == "<init>", descriptor == "(Ljava/lang/CharSequence;)V" { return true }
        if !isStatic, name == "ensureCapacity", descriptor == "(I)V" { return true }
        if !isStatic, name == "trimToSize", descriptor == "()V" { return true }
        if !isStatic, name == "getChars", descriptor == "(II[CI)V" { return true }
        if !isStatic, name == "subSequence", descriptor == "(II)Ljava/lang/CharSequence;" { return true }
        if !isStatic, name == "lastIndexOf", descriptor == "(Ljava/lang/String;I)I" { return true }
        if !isStatic, name == "repeat", descriptor == "(Ljava/lang/CharSequence;I)Ljava/lang/StringBuilder;" {
            return true
        }
        if !isStatic, name == "codePointAt" || name == "codePointBefore", descriptor == "(I)I" { return true }
        if !isStatic, name == "codePointCount" || name == "offsetByCodePoints", descriptor == "(II)I" {
            return true
        }
        if !isStatic, name == "insert" {
            return descriptor == "(ILjava/lang/Object;)Ljava/lang/StringBuilder;"
                || descriptor == "(IZ)Ljava/lang/StringBuilder;"
                || descriptor == "(IJ)Ljava/lang/StringBuilder;"
                || descriptor == "(IF)Ljava/lang/StringBuilder;"
                || descriptor == "(ID)Ljava/lang/StringBuilder;"
                || descriptor == "(I[C)Ljava/lang/StringBuilder;"
                || descriptor == "(I[CII)Ljava/lang/StringBuilder;"
                || descriptor == "(ILjava/lang/CharSequence;)Ljava/lang/StringBuilder;"
                || descriptor == "(ILjava/lang/CharSequence;II)Ljava/lang/StringBuilder;"
        }
    }
    // FormatSpecifier calls these through the interfaces. Only String and
    // StringBuilder have runtime representations; other receivers fail.
    if !isStatic, owner == "java/lang/CharSequence" {
        if name == "length", descriptor == "()I" { return true }
        if name == "charAt", descriptor == "(I)C" { return true }
        if name == "subSequence", descriptor == "(II)Ljava/lang/CharSequence;" { return true }
        if name == "toString", descriptor == "()Ljava/lang/String;" { return true }
    }
    if !isStatic, owner == "java/lang/Appendable", name == "append" {
        return descriptor == "(Ljava/lang/CharSequence;)Ljava/lang/Appendable;"
            || descriptor == "(Ljava/lang/CharSequence;II)Ljava/lang/Appendable;"
            || descriptor == "(C)Ljava/lang/Appendable;"
    }
    // Intrinsic exception construction and messages.
    if isIntrinsicException(owner), !isStatic, name == "<init>" {
        if descriptor == "()V" || descriptor == "(Ljava/lang/String;)V"
            || descriptor == "(Ljava/lang/Throwable;)V"
            || descriptor == "(Ljava/lang/String;Ljava/lang/Throwable;)V"
            || descriptor == "(Ljava/lang/String;Ljava/lang/Throwable;ZZ)V"
        {
            return true
        }
        // JDK AssertionError(long) is String.valueOf of the long. The
        // Object constructor is String.valueOf of the argument. Other
        // exceptions do not get these constructors.
        if owner == "java/lang/AssertionError", descriptor == "(J)V" { return true }
        if owner == "java/lang/AssertionError", descriptor == "(I)V" { return true }
        if owner == "java/lang/AssertionError", descriptor == "(Ljava/lang/Object;)V" { return true }
        if isIndexConstructor(owner: owner, descriptor: descriptor) { return true }
    }
    if !isStatic, isInheritedRuntimeMethod(owner: owner, name: name, descriptor: descriptor) { return true }
    // Object defaults (filled into vtables; overrides compile normally).
    // Closed list: anything else on Object answers false HERE and never
    // reaches the owner-agnostic entries below, so wait/notify must be
    // listed explicitly.
    if !isStatic, owner == "java/lang/Object" {
        return (name == "toString" && descriptor == "()Ljava/lang/String;")
            || (name == "hashCode" && descriptor == "()I")
            || (name == "equals" && descriptor == "(Ljava/lang/Object;)Z")
            || (name == "getClass" && descriptor == "()Ljava/lang/Class;")
            || (name == "clone" && descriptor == "()Ljava/lang/Object;")
            || (name == "wait"
                && (descriptor == "()V" || descriptor == "(J)V" || descriptor == "(JI)V"))
            || (name == "notify" && descriptor == "()V")
            || (name == "notifyAll" && descriptor == "()V")
    }
    // Class tokens are runtime metadata, not compiled `java.lang.Class`.
    if !isStatic, owner == "java/lang/Class" {
        if name == "getComponentType", descriptor == "()Ljava/lang/Class;" { return true }
        if name == "descriptorString", descriptor == "()Ljava/lang/String;" { return true }
        // Simple name of the class token. Not Class.forName and not a Class object.
        if name == "getSimpleName", descriptor == "()Ljava/lang/String;" { return true }
        // The receiver is a class token, not an object. Never vtable-dispatch it.
        if name == "desiredAssertionStatus", descriptor == "()Z" { return true }
        if name == "getName", descriptor == "()Ljava/lang/String;" { return true }
        if name == "isInstance", descriptor == "(Ljava/lang/Object;)Z" { return true }
        if name == "getClassLoader", descriptor == "()Ljava/lang/ClassLoader;" { return true }
        if name == "getGenericInterfaces", descriptor == "()[Ljava/lang/reflect/Type;" { return true }
        if name == "getDeclaredMethods", descriptor == "()[Ljava/lang/reflect/Method;" { return true }
        if name == "getDeclaredConstructors", descriptor == "()[Ljava/lang/reflect/Constructor;" {
            return true
        }
        if name == "getDeclaredFields", descriptor == "()[Ljava/lang/reflect/Field;" { return true }
        if name == "getDeclaredField", descriptor == "(Ljava/lang/String;)Ljava/lang/reflect/Field;" {
            return true
        }
        if name == "getField", descriptor == "(Ljava/lang/String;)Ljava/lang/reflect/Field;" { return true }
        if name == "getFields", descriptor == "()[Ljava/lang/reflect/Field;" { return true }
        if name == "getDeclaredMethod",
            descriptor == "(Ljava/lang/String;[Ljava/lang/Class;)Ljava/lang/reflect/Method;" {
            return true
        }
        if name == "getMethod",
            descriptor == "(Ljava/lang/String;[Ljava/lang/Class;)Ljava/lang/reflect/Method;" {
            return true
        }
        if name == "getMethods", descriptor == "()[Ljava/lang/reflect/Method;" { return true }
        if name == "getDeclaredConstructor",
            descriptor == "([Ljava/lang/Class;)Ljava/lang/reflect/Constructor;" {
            return true
        }
        if name == "getConstructor",
            descriptor == "([Ljava/lang/Class;)Ljava/lang/reflect/Constructor;" {
            return true
        }
        if name == "getConstructors", descriptor == "()[Ljava/lang/reflect/Constructor;" {
            return true
        }
        // Class-token queries answered from closed-image metadata (names,
        // superclass links, and the interface/modifier registries): no
        // compiled java.lang.Class needed, never vtable-dispatched.
        if name == "isArray", descriptor == "()Z" { return true }
        if name == "componentType", descriptor == "()Ljava/lang/Class;" { return true }
        if name == "isAssignableFrom", descriptor == "(Ljava/lang/Class;)Z" { return true }
        if name == "isInterface", descriptor == "()Z" { return true }
        if name == "isAnnotation", descriptor == "()Z" { return true }
        if name == "isPrimitive", descriptor == "()Z" { return true }
        if name == "getModifiers", descriptor == "()I" { return true }
        if name == "getSuperclass", descriptor == "()Ljava/lang/Class;" { return true }
        if name == "arrayType", descriptor == "()Ljava/lang/Class;" { return true }
        if name == "getPackageName", descriptor == "()Ljava/lang/String;" { return true }
        if name == "getTypeName", descriptor == "()Ljava/lang/String;" { return true }
        if name == "getCanonicalName", descriptor == "()Ljava/lang/String;" { return true }
        if name == "getInterfaces", descriptor == "()[Ljava/lang/Class;" { return true }
        if name == "cast", descriptor == "(Ljava/lang/Object;)Ljava/lang/Object;" { return true }
        if name == "getTypeParameters", descriptor == "()[Ljava/lang/reflect/TypeVariable;" {
            return true
        }
        // Enum/synthetic status read off the class-file flags in the
        // reflect bundle; no Signature data needed.
        if name == "isEnum", descriptor == "()Z" { return true }
        if name == "isSynthetic", descriptor == "()Z" { return true }
        if name == "toString", descriptor == "()Ljava/lang/String;" { return true }
        if name == "hashCode", descriptor == "()I" { return true }
        if name == "equals", descriptor == "(Ljava/lang/Object;)Z" { return true }
        // Checked downcast of the token itself; the runtime throws
        // ClassCastException on mismatch like the JDK.
        if name == "asSubclass", descriptor == "(Ljava/lang/Class;)Ljava/lang/Class;" { return true }
        // Private JDK accessor; answers the same application loader as the
        // public getClassLoader hook.
        if name == "getClassLoader0", descriptor == "()Ljava/lang/ClassLoader;" { return true }
        if name == "getDeclaredAnnotation",
            descriptor == "(Ljava/lang/Class;)Ljava/lang/annotation/Annotation;" { return true }
        // No closed-image meaning (protection domains,
        // signer tables, nest/outer metadata, generic signatures, enum
        // constant tables); these compile and abort loudly at run time
        // naming the method instead of miscompiling.
        if !isStatic {
            switch (name, descriptor) {
            case ("setSigners", "([Ljava/lang/Object;)V"),
                ("newInstance", "()Ljava/lang/Object;"),
                ("getGenericSuperclass", "()Ljava/lang/reflect/Type;"):
                return true
            default:
                break
            }
        }
    }
    // Modifier bit tests are pure integer ops on the argument.
    if isStatic, owner == "java/lang/reflect/Modifier", descriptor == "(I)Z" {
        return name == "isPublic" || name == "isPrivate" || name == "isProtected"
            || name == "isStatic" || name == "isFinal" || name == "isSynchronized"
            || name == "isVolatile" || name == "isTransient" || name == "isNative"
            || name == "isInterface" || name == "isAbstract" || name == "isStrict"
    }
    // jdk.internal.misc.Unsafe has no instance in a closed image: getUnsafe
    // answers null and no operation reads its receiver. isBigEndian answers
    // from a byte-order probe, and the operations in `unsafeOperation` compile
    // to plain or atomic memory accesses. Any other Unsafe use is rejected.
    if !isStatic, owner == "jdk/internal/misc/Unsafe", name == "isBigEndian" || name == "unalignedAccess",
        descriptor == "()Z" {
        return true
    }
    if isMethodHandleCall(owner: owner, name: name) { return true }
    if isVarHandleHook(owner: owner, name: name, isStatic: isStatic, isLoaded: isLoaded) { return true }
    if !isStatic, unsafeOperation(owner: owner, name: name, descriptor: descriptor) != nil {
        return true
    }
    // Per-thread probe that ConcurrentHashMap uses to spread its counters.
    // The JDK keeps it in java.lang.Thread fields; the runtime owns Thread.
    if isStatic, owner == "java/util/concurrent/ThreadLocalRandom" {
        switch (name, descriptor) {
        case ("getProbe", "()I"), ("localInit", "()V"), ("advanceProbe", "(I)I"), ("nextSecondarySeed", "()I"),
            ("eraseThreadLocals", "(Ljava/lang/Thread;)V"): return true
        default: break
        }
    }
    if isComparableClassFor(owner: owner, name: name, descriptor: descriptor) { return true }
    if isStatic, owner == lockSupportOwner {
        return lockSupportFunction(name: name, descriptor: descriptor) != nil
    }
    if isStatic, beanHook(owner: owner, name: name) != nil { return true }
    if isPlatformHook(owner: owner, name: name, descriptor: descriptor, isStatic: isStatic) { return true }
    if !isStatic, isReferenceNative(owner: owner, name: name) { return true }
    // Counts finalizable objects for diagnostics; there is no finalizer.
    if isStatic, owner == "jdk/internal/misc/VM", name == "addFinalRefCount" { return true }
    if isStatic, owner == "java/lang/reflect/Array" {
        switch (name, descriptor) {
        case ("getLength", "(Ljava/lang/Object;)I"),
            ("get", "(Ljava/lang/Object;I)Ljava/lang/Object;"),
            ("set", "(Ljava/lang/Object;ILjava/lang/Object;)V"),
            ("newInstance", "(Ljava/lang/Class;I)Ljava/lang/Object;"),
            ("newInstance", "(Ljava/lang/Class;[I)Ljava/lang/Object;"):
            return true
        default: break
        }
    }
    // StringUTF16 answers endianness from Unsafe in its <clinit>; the probe
    // below reports the platform fact so the class initializes correctly.
    if isStatic, owner == "java/lang/StringUTF16", name == "isBigEndian",
        descriptor == "()Z" {
        return true
    }
    if !isStatic, owner == "java/lang/reflect/Method",
        name == "invoke", descriptor == "(Ljava/lang/Object;[Ljava/lang/Object;)Ljava/lang/Object;" {
        return true
    }
    if !isStatic, owner == "java/lang/reflect/Constructor",
        name == "newInstance", descriptor == "([Ljava/lang/Object;)Ljava/lang/Object;" {
        return true
    }
    if !isStatic, owner == "java/lang/reflect/Method", name == "getName",
        descriptor == "()Ljava/lang/String;" {
        return true
    }
    if !isStatic, owner == "java/lang/reflect/Method", name == "getDeclaringClass",
        descriptor == "()Ljava/lang/Class;" {
        return true
    }
    if !isStatic, owner == "java/lang/reflect/Method", name == "getModifiers",
        descriptor == "()I" {
        return true
    }
    if !isStatic, owner == "java/lang/reflect/Method", name == "isVarArgs",
        descriptor == "()Z" {
        return true
    }
    if !isStatic, owner == "java/lang/reflect/Method" {
        switch (name, descriptor) {
        case ("getReturnType", "()Ljava/lang/Class;"),
            ("getParameterTypes", "()[Ljava/lang/Class;"),
            ("getExceptionTypes", "()[Ljava/lang/Class;"),
            ("getParameterCount", "()I"),
            ("isBridge", "()Z"),
            ("isSynthetic", "()Z"),
            // Structural identity over the shared bundle entry; hashCode is
            // consistent with it. toString follows the JDK header format.
            ("equals", "(Ljava/lang/Object;)Z"),
            ("hashCode", "()I"),
            ("toString", "()Ljava/lang/String;"),
            // Exact from flags plus the declaring interface bit.
            ("isDefault", "()Z"):
            return true
        default:
            break
        }
    }
    if !isStatic, owner == "java/lang/reflect/Method", name == "getDeclaredAnnotation",
        descriptor == "(Ljava/lang/Class;)Ljava/lang/annotation/Annotation;" {
        return true
    }
    if !isStatic, owner == "java/lang/reflect/Constructor" {
        switch (name, descriptor) {
        case ("getName", "()Ljava/lang/String;"),
            ("getDeclaringClass", "()Ljava/lang/Class;"),
            ("getModifiers", "()I"),
            ("getParameterTypes", "()[Ljava/lang/Class;"),
            ("getParameterCount", "()I"),
            ("getExceptionTypes", "()[Ljava/lang/Class;"),
            ("isVarArgs", "()Z"),
            ("isSynthetic", "()Z"):
            return true
        default:
            break
        }
    }
    // setAccessible-style calls are emitted against Field/Method/
    // Constructor (the reference type), not AccessibleObject itself.
    // isAccessible answers the stored flag, like the JDK.
    if !isStatic,
        owner == "java/lang/reflect/AccessibleObject" || owner == "java/lang/reflect/Field"
        || owner == "java/lang/reflect/Method" || owner == "java/lang/reflect/Constructor",
        (name == "setAccessible" && descriptor == "(Z)V")
        || (name == "trySetAccessible" && descriptor == "()Z")
        || (name == "canAccess" && descriptor == "(Ljava/lang/Object;)Z")
        || (name == "isAccessible" && descriptor == "()Z") { return true }
    if !isStatic, owner == "java/lang/reflect/Field" {
        switch (name, descriptor) {
        case ("get", "(Ljava/lang/Object;)Ljava/lang/Object;"),
            ("set", "(Ljava/lang/Object;Ljava/lang/Object;)V"),
            ("getBoolean", "(Ljava/lang/Object;)Z"),
            ("getByte", "(Ljava/lang/Object;)B"),
            ("getChar", "(Ljava/lang/Object;)C"),
            ("getShort", "(Ljava/lang/Object;)S"),
            ("getInt", "(Ljava/lang/Object;)I"),
            ("getLong", "(Ljava/lang/Object;)J"),
            ("getFloat", "(Ljava/lang/Object;)F"),
            ("getDouble", "(Ljava/lang/Object;)D"),
            ("setBoolean", "(Ljava/lang/Object;Z)V"),
            ("setByte", "(Ljava/lang/Object;B)V"),
            ("setChar", "(Ljava/lang/Object;C)V"),
            ("setShort", "(Ljava/lang/Object;S)V"),
            ("setInt", "(Ljava/lang/Object;I)V"),
            ("setLong", "(Ljava/lang/Object;J)V"),
            ("setFloat", "(Ljava/lang/Object;F)V"),
            ("setDouble", "(Ljava/lang/Object;D)V"),
            ("getName", "()Ljava/lang/String;"),
            ("getType", "()Ljava/lang/Class;"),
            ("getModifiers", "()I"),
            ("getDeclaringClass", "()Ljava/lang/Class;"),
            ("isSynthetic", "()Z"),
            ("isEnumConstant", "()Z"):
            return true
        default:
            break
        }
    }
    if isStatic, owner == "java/lang/reflect/Proxy", name == "newProxyInstance",
        descriptor == "(Ljava/lang/ClassLoader;[Ljava/lang/Class;Ljava/lang/reflect/InvocationHandler;)Ljava/lang/Object;" {
        return true
    }
    // Annotation queries (RUNTIME retention only).
    if !isStatic,
        owner == "java/lang/Class" || owner == "java/lang/reflect/Method"
        || owner == "java/lang/reflect/Field" || owner == "java/lang/reflect/Constructor",
        (name == "getAnnotation" && descriptor == "(Ljava/lang/Class;)Ljava/lang/annotation/Annotation;")
        || ((name == "getAnnotations" || name == "getDeclaredAnnotations")
            && descriptor == "()[Ljava/lang/annotation/Annotation;")
        || (name == "isAnnotationPresent" && descriptor == "(Ljava/lang/Class;)Z") {
        return true
    }
    if isStatic, owner == "java/lang/Class" {
        if name == "getPrimitiveClass", descriptor == "(Ljava/lang/String;)Ljava/lang/Class;" {
            return true
        }
        if name == "forName", descriptor == "(Ljava/lang/String;)Ljava/lang/Class;" { return true }
        if name == "forName", descriptor == "(Ljava/lang/String;Z)Ljava/lang/Class;" { return true }
    }
    if isStatic, owner == "java/lang/Integer", name == "valueOf", descriptor == "(I)Ljava/lang/Integer;" {
        return true
    }
    if isStatic, owner == "java/lang/Integer", name == "parseInt",
        descriptor == "(Ljava/lang/String;)I" || descriptor == "(Ljava/lang/String;I)I" {
        return true
    }
    if isStatic, owner == "java/lang/Integer", name == "parseUnsignedInt",
        descriptor == "(Ljava/lang/String;)I" {
        return true
    }
    if isStatic, owner == "java/lang/Integer",
        (name == "toBinaryString" || name == "toOctalString"),
        descriptor == "(I)Ljava/lang/String;" {
        return true
    }
    if isStatic, owner == "java/lang/Integer",
        (name == "highestOneBit" || name == "numberOfLeadingZeros" || name == "signum"),
        descriptor == "(I)I" {
        return true
    }
    if isStatic, owner == "java/lang/Integer", name == "compare", descriptor == "(II)I" {
        return true
    }
    if isStatic, owner == "java/lang/Long", name == "parseLong",
        descriptor == "(Ljava/lang/String;I)J" {
        return true
    }
    if isStatic, owner == "java/lang/Double", name == "toString", descriptor == "(D)Ljava/lang/String;" {
        return true
    }
    if isStatic, owner == "java/lang/Double", name == "isFinite", descriptor == "(D)Z" {
        return true
    }
    if isStatic, owner == "java/lang/Float", name == "toString", descriptor == "(F)Ljava/lang/String;" {
        return true
    }
    if isStatic, owner == "java/lang/Boolean",
        (name == "logicalAnd" || name == "logicalOr" || name == "logicalXor"),
        descriptor == "(ZZ)Z" {
        return true
    }
    if isStatic, owner == "java/lang/Integer", name == "valueOf",
        descriptor == "(Ljava/lang/String;)Ljava/lang/Integer;" {
        return true
    }
    if isStatic, owner == "java/lang/Integer", name == "bitCount", descriptor == "(I)I" {
        return true
    }
    if isStatic, owner == "java/lang/Long", name == "toString", descriptor == "(J)Ljava/lang/String;" {
        return true
    }
    if isStatic, owner == "java/lang/Double", name == "parseDouble", descriptor == "(Ljava/lang/String;)D" {
        return true
    }
    if isStatic, owner == "java/lang/Float", name == "parseFloat", descriptor == "(Ljava/lang/String;)F" {
        return true
    }
    if isStatic, owner == "java/lang/Boolean", name == "toString", descriptor == "(Z)Ljava/lang/String;" {
        return true
    }
    if isStatic, owner == "java/lang/Character" {
        switch (name, descriptor) {
        case ("isDigit", "(C)Z"), ("isLetter", "(C)Z"), ("isWhitespace", "(C)Z"),
            ("isUpperCase", "(C)Z"), ("isLowerCase", "(C)Z"),
            ("digit", "(CI)I"), ("getNumericValue", "(C)I"),
            ("toUpperCase", "(C)C"), ("toLowerCase", "(C)C"),
            ("toString", "(C)Ljava/lang/String;"),
            ("toString", "(I)Ljava/lang/String;"),
            ("charCount", "(I)I"),
            ("isBmpCodePoint", "(I)Z"),
            ("isSupplementaryCodePoint", "(I)Z"),
            ("isSurrogate", "(C)Z"),
            ("isLetterOrDigit", "(C)Z"),
            ("compare", "(CC)I"),
            ("hashCode", "(C)I"),
            ("toChars", "(I)[C"),
            ("forDigit", "(II)C"),
            ("isDefined", "(C)Z"),
            ("getType", "(C)I"), ("getType", "(I)I"),
            ("isJavaIdentifierStart", "(C)Z"), ("isJavaIdentifierStart", "(I)Z"),
            ("isJavaIdentifierPart", "(C)Z"), ("isJavaIdentifierPart", "(I)Z"),
            ("isSpaceChar", "(C)Z"),
            ("isTitleCase", "(C)Z"),
            ("toTitleCase", "(C)C"), ("toTitleCase", "(I)I"),
            ("toUpperCase", "(I)I"), ("toLowerCase", "(I)I"),
            ("isDigit", "(I)Z"), ("isLetter", "(I)Z"), ("isWhitespace", "(I)Z"),
            ("digit", "(II)I"),
            ("isLowerCase", "(I)Z"), ("isUpperCase", "(I)Z"),
            ("isDefined", "(I)Z"):
            return true
        default: break
        }
    }
    if isStatic, owner == "java/lang/Integer", name == "toString", descriptor == "(I)Ljava/lang/String;" {
        return true
    }
    if isStatic, owner == "java/lang/Integer", name == "toHexString", descriptor == "(I)Ljava/lang/String;" {
        return true
    }
    if isStatic, owner == "java/lang/Long", name == "parseLong", descriptor == "(Ljava/lang/String;)J" {
        return true
    }
    if isStatic, owner == "java/lang/Long", name == "toHexString", descriptor == "(J)Ljava/lang/String;" {
        return true
    }
    if isStatic, owner == "java/lang/Integer" {
        if name == "toUnsignedString",
            descriptor == "(I)Ljava/lang/String;" || descriptor == "(II)Ljava/lang/String;" {
            return true
        }
        if name == "compareUnsigned" || name == "divideUnsigned" || name == "remainderUnsigned"
            || name == "sum" || name == "max" || name == "min",
            descriptor == "(II)I" {
            return true
        }
        if name == "parseUnsignedInt", descriptor == "(Ljava/lang/String;I)I" { return true }
        if name == "decode", descriptor == "(Ljava/lang/String;)Ljava/lang/Integer;" { return true }
        if name == "reverse" || name == "reverseBytes", descriptor == "(I)I" { return true }
        if name == "rotateLeft" || name == "rotateRight", descriptor == "(II)I" { return true }
        if name == "toUnsignedLong", descriptor == "(I)J" { return true }
    }
    if isStatic, owner == "java/lang/Long" {
        if name == "toUnsignedString",
            descriptor == "(J)Ljava/lang/String;" || descriptor == "(JI)Ljava/lang/String;" {
            return true
        }
        if name == "compareUnsigned", descriptor == "(JJ)I" { return true }
        if name == "parseUnsignedLong", descriptor == "(Ljava/lang/String;)J" { return true }
        if name == "bitCount", descriptor == "(J)I" { return true }
        if name == "reverse", descriptor == "(J)J" { return true }
    }
    if isStatic, owner == "java/lang/Boolean", name == "compare", descriptor == "(ZZ)I" {
        return true
    }
    if isStatic, owner == "java/lang/Boolean", name == "parseBoolean", descriptor == "(Ljava/lang/String;)Z" {
        return true
    }
    if isStatic, owner == "java/lang/Float" {
        if name == "floatToIntBits", descriptor == "(F)I" { return true }
        if name == "isNaN", descriptor == "(F)Z" { return true }
        if name == "isInfinite", descriptor == "(F)Z" { return true }
        if name == "isFinite", descriptor == "(F)Z" { return true }
    }
    if isStatic, owner == "java/lang/Double" {
        if name == "doubleToLongBits", descriptor == "(D)J" { return true }
        if name == "isNaN", descriptor == "(D)Z" { return true }
        if name == "isInfinite", descriptor == "(D)Z" { return true }
        if name == "compare", descriptor == "(DD)I" { return true }
    }
    if !isStatic, owner == "java/lang/Integer", name == "intValue", descriptor == "()I" {
        return true
    }
    if !isStatic, owner == "java/lang/Integer", name == "equals",
        descriptor == "(Ljava/lang/Object;)Z"
    {
        return true
    }
    if !isStatic, unloadedWrapperBinaries.contains(owner), name == "hashCode", descriptor == "()I" {
        return true
    }
    if !isStatic, unloadedWrapperBinaries.contains(owner), name == "equals",
        descriptor == "(Ljava/lang/Object;)Z"
    {
        return true
    }
    if isStatic, owner == "java/lang/Long", name == "valueOf", descriptor == "(J)Ljava/lang/Long;" {
        return true
    }
    if !isStatic, owner == "java/lang/Long", name == "longValue", descriptor == "()J" {
        return true
    }
    if isStatic, owner == "java/lang/Byte", name == "valueOf", descriptor == "(B)Ljava/lang/Byte;" {
        return true
    }
    if !isStatic, owner == "java/lang/Byte", name == "byteValue", descriptor == "()B" {
        return true
    }
    if isStatic, owner == "java/lang/Short", name == "valueOf", descriptor == "(S)Ljava/lang/Short;" {
        return true
    }
    if !isStatic, owner == "java/lang/Short", name == "shortValue", descriptor == "()S" {
        return true
    }
    if isStatic, owner == "java/lang/Character", name == "valueOf", descriptor == "(C)Ljava/lang/Character;" {
        return true
    }
    if !isStatic, owner == "java/lang/Character", name == "charValue", descriptor == "()C" {
        return true
    }
    if isStatic, owner == "java/lang/Float", name == "valueOf", descriptor == "(F)Ljava/lang/Float;" {
        return true
    }
    if !isStatic, owner == "java/lang/Float", name == "floatValue", descriptor == "()F" {
        return true
    }
    if isStatic, owner == "java/lang/Double", name == "valueOf", descriptor == "(D)Ljava/lang/Double;" {
        return true
    }
    if !isStatic, owner == "java/lang/Double", name == "doubleValue", descriptor == "()D" {
        return true
    }
    if isStatic, owner == "java/util/Objects", name == "requireNonNull",
        descriptor == "(Ljava/lang/Object;)Ljava/lang/Object;" {
        return true
    }
    if isStatic, owner == "java/util/Objects", name == "equals",
        descriptor == "(Ljava/lang/Object;Ljava/lang/Object;)Z" {
        return true
    }
    if isStatic, owner == "java/util/Objects", (name == "isNull" || name == "nonNull"),
        descriptor == "(Ljava/lang/Object;)Z" {
        return true
    }
    if isStatic, owner == "java/util/Objects", name == "checkIndex", descriptor == "(II)I" {
        return true
    }
    if isStatic, owner == "java/util/Objects", name == "requireNonNullElse",
        descriptor == "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;" {
        return true
    }
    if isStatic, owner == "java/util/Objects", name == "checkFromToIndex" || name == "checkFromIndexSize",
        descriptor == "(III)I" {
        return true
    }
    if isStatic, owner == "java/util/Objects", name == "hashCode", descriptor == "(Ljava/lang/Object;)I" {
        return true
    }
    if isStatic, owner == "java/util/Objects", name == "hash",
        descriptor == "([Ljava/lang/Object;)I" {
        return true
    }
    if isStatic, owner == "java/util/Objects", name == "toString",
        descriptor == "(Ljava/lang/Object;)Ljava/lang/String;" {
        return true
    }
    if isStatic, owner == "java/util/Objects", name == "toString",
        descriptor == "(Ljava/lang/Object;Ljava/lang/String;)Ljava/lang/String;" {
        return true
    }
    if isStatic, owner == "java/util/Objects", name == "requireNonNull",
        descriptor == "(Ljava/lang/Object;Ljava/lang/String;)Ljava/lang/Object;" {
        return true
    }
    if !isStatic, name == "wait",
        descriptor == "()V" || descriptor == "(J)V" || descriptor == "(JI)V" {
        return true
    }
    if !isStatic, name == "notify", descriptor == "()V" { return true }
    if !isStatic, name == "notifyAll", descriptor == "()V" { return true }
    if !isStatic, owner == "java/lang/Thread" {
        if name == "start", descriptor == "()V" { return true }
        if name == "join", descriptor == "()V" { return true }
        if name == "interrupt", descriptor == "()V" { return true }
        if name == "isInterrupted", descriptor == "()Z" { return true }
        if name == "<init>", descriptor == "(Ljava/lang/Runnable;)V" { return true }
        if name == "<init>", descriptor == "(Ljava/lang/Runnable;Ljava/lang/String;)V" { return true }
    }
    if isStatic, owner == "java/lang/Thread", name == "interrupted",
        descriptor == "()Z" {
        return true
    }
    // A spin hint with no semantics: a no-op is exactly correct.
    if isStatic, owner == "java/lang/Thread", name == "onSpinWait" || name == "yield",
        descriptor == "()V" {
        return true
    }
    if isStatic, owner == "java/util/regex/Pattern", name == "compile",
        descriptor == "(Ljava/lang/String;)Ljava/util/regex/Pattern;" {
        return true
    }
    if isStatic, owner == "java/util/regex/Pattern", name == "matches",
        descriptor == "(Ljava/lang/String;Ljava/lang/CharSequence;)Z" {
        return true
    }
    if !isStatic, owner == "java/util/regex/Pattern", name == "matcher",
        descriptor == "(Ljava/lang/CharSequence;)Ljava/util/regex/Matcher;" {
        return true
    }
    if !isStatic, owner == "java/util/regex/Matcher",
        (name == "find" || name == "matches"), descriptor == "()Z" {
        return true
    }
    if !isStatic, owner == "java/util/regex/Matcher",
        (name == "start" || name == "end"), descriptor == "()I" {
        return true
    }
    if !isStatic, owner == "java/util/regex/Matcher", name == "group",
        descriptor == "()Ljava/lang/String;" {
        return true
    }
    if !isStatic, owner == "java/lang/Throwable" {
        if name == "toString", descriptor == "()Ljava/lang/String;" { return true }
    }
    if !isStatic, isIntrinsicException(owner), name == "toString", descriptor == "()Ljava/lang/String;" {
        return true
    }
    if !isStatic, owner == "java/util/concurrent/atomic/AtomicInteger" {
        switch (name, descriptor) {
        case ("<init>", "()V"), ("<init>", "(I)V"), ("get", "()I"), ("incrementAndGet", "()I"),
            ("compareAndSet", "(II)Z"):
            return true
        default: break
        }
    }
    if !isStatic, owner == "java/util/concurrent/atomic/AtomicLong" {
        switch (name, descriptor) {
        case ("<init>", "(J)V"), ("addAndGet", "(J)J"), ("get", "()J"),
            ("compareAndSet", "(JJ)Z"):
            return true
        default: break
        }
    }
    if !isStatic, owner == "java/net/ServerSocket" {
        if name == "<init>", descriptor == "(I)V" { return true }
        if name == "setSoTimeout", descriptor == "(I)V" { return true }
        if name == "getLocalPort", descriptor == "()I" { return true }
        if name == "accept", descriptor == "()Ljava/net/Socket;" { return true }
        if name == "close", descriptor == "()V" { return true }
    }
    if !isStatic, owner == "java/net/Socket" {
        if name == "<init>", descriptor == "()V" { return true }
        if name == "<init>", descriptor == "(Ljava/lang/String;I)V" { return true }
        if name == "connect", descriptor == "(Ljava/net/SocketAddress;I)V" { return true }
        if name == "getOutputStream", descriptor == "()Ljava/io/OutputStream;" { return true }
        if name == "getInputStream", descriptor == "()Ljava/io/InputStream;" { return true }
        if name == "isConnected", descriptor == "()Z" { return true }
        if name == "getPort", descriptor == "()I" { return true }
        if name == "close", descriptor == "()V" { return true }
    }
    if isStatic, owner == "java/net/InetSocketAddress", name == "<init>",
        descriptor == "(Ljava/lang/String;I)V" {
        return true
    }
    if !isStatic, owner == "java/util/concurrent/atomic/AtomicReference" {
        switch (name, descriptor) {
        case ("<init>", "(Ljava/lang/Object;)V"), ("compareAndSet", "(Ljava/lang/Object;Ljava/lang/Object;)Z"),
            ("get", "()Ljava/lang/Object;"):
            return true
        default: break
        }
    }
    if isStatic, owner == "java/lang/System", name == "arraycopy",
        descriptor == "(Ljava/lang/Object;ILjava/lang/Object;II)V" {
        return true
    }
    if isStatic, owner == "java/lang/System", name == "identityHashCode",
        descriptor == "(Ljava/lang/Object;)I" {
        return true
    }
    if isStatic, owner == "java/lang/Thread", name == "currentThread",
        descriptor == "()Ljava/lang/Thread;" {
        return true
    }
    if isStatic, owner == "jdk/internal/reflect/Reflection", name == "getCallerClass",
        descriptor == "()Ljava/lang/Class;" {
        return true
    }
    if !isStatic, owner == "java/lang/Thread" {
        if name == "threadId", descriptor == "()J" { return true }
        if name == "getId", descriptor == "()J" { return true }
        if name == "getContextClassLoader", descriptor == "()Ljava/lang/ClassLoader;" { return true }
        if name == "getName", descriptor == "()Ljava/lang/String;" { return true }
        if name == "isAlive", descriptor == "()Z" { return true }
    }
    if isStatic, owner == "java/lang/System", name == "currentTimeMillis", descriptor == "()J" {
        return true
    }
    if isStatic, owner == "java/lang/System", name == "gc", descriptor == "()V" {
        return true
    }
    if isStatic, owner == "java/lang/System", name == "getenv",
        descriptor == "(Ljava/lang/String;)Ljava/lang/String;" {
        return true
    }
    if isStatic, owner == "java/lang/Thread", name == "sleep", descriptor == "(J)V" {
        return true
    }
    if isStatic, owner == "java/lang/System", name == "nanoTime", descriptor == "()J" {
        return true
    }
    if isStatic, owner == "java/lang/System", name == "lineSeparator",
        descriptor == "()Ljava/lang/String;" {
        return true
    }
    if isStatic, owner == "java/lang/System", name == "getProperty" {
        switch descriptor {
        case "(Ljava/lang/String;)Ljava/lang/String;",
            "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;":
            return true
        default: break
        }
    }
    if isStatic, owner == "java/lang/System", name == "setProperty",
        descriptor == "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;" {
        return true
    }
    if isStatic, owner == "java/lang/StackWalker", name == "getInstance", !isLoaded,
        descriptor == "(Ljava/lang/StackWalker$Option;)Ljava/lang/StackWalker;" {
        return true
    }
    if !isStatic, owner == "java/lang/StackWalker", name == "walk", !isLoaded,
        descriptor == "(Ljava/util/function/Function;)Ljava/lang/Object;" {
        return true
    }
    if isStatic, owner == "java/util/Optional", name == "empty",
        descriptor == "()Ljava/util/Optional;" {
        return true
    }
    if isStatic, owner == "java/util/Optional",
        (name == "of" || name == "ofNullable"),
        descriptor == "(Ljava/lang/Object;)Ljava/util/Optional;" {
        return true
    }
    if !isStatic, owner == "java/util/Optional", name == "orElse",
        descriptor == "(Ljava/lang/Object;)Ljava/lang/Object;" {
        return true
    }
    if !isStatic, owner == "java/util/Optional" {
        if name == "isPresent", descriptor == "()Z" { return true }
        if name == "isEmpty", descriptor == "()Z" { return true }
        if name == "get", descriptor == "()Ljava/lang/Object;" { return true }
        if name == "orElseThrow", descriptor == "()Ljava/lang/Object;" { return true }
        if name == "map", descriptor == "(Ljava/util/function/Function;)Ljava/util/Optional;" { return true }
        if name == "filter", descriptor == "(Ljava/util/function/Predicate;)Ljava/util/Optional;" { return true }
        if name == "ifPresent", descriptor == "(Ljava/util/function/Consumer;)V" { return true }
        if name == "orElseGet", descriptor == "(Ljava/util/function/Supplier;)Ljava/lang/Object;" { return true }
        if name == "flatMap", descriptor == "(Ljava/util/function/Function;)Ljava/util/Optional;" { return true }
        if name == "or", descriptor == "(Ljava/util/function/Supplier;)Ljava/util/Optional;" { return true }
        if name == "ifPresentOrElse",
            descriptor == "(Ljava/util/function/Consumer;Ljava/lang/Runnable;)V" { return true }
        if name == "equals", descriptor == "(Ljava/lang/Object;)Z" { return true }
        if name == "hashCode", descriptor == "()I" { return true }
        if name == "toString", descriptor == "()Ljava/lang/String;" { return true }
        if name == "orElseThrow", descriptor == "(Ljava/util/function/Supplier;)Ljava/lang/Object;" {
            return true
        }
    }
    if isStatic, owner == "java/lang/Runtime", name == "getRuntime",
        descriptor == "()Ljava/lang/Runtime;" {
        return true
    }
    if !isStatic, owner == "java/lang/Runtime", name == "availableProcessors",
        descriptor == "()I" {
        return true
    }
    if isStatic, owner == "jdk/internal/misc/VM", name == "getSavedProperty",
        descriptor == "(Ljava/lang/String;)Ljava/lang/String;" {
        return true
    }
    if isStatic, owner == "jdk/internal/misc/CDS" {
        if name == "initializeFromArchive", descriptor == "(Ljava/lang/Class;)V" { return true }
        if name == "getRandomSeedForDumping", descriptor == "()J" { return true }
    }
    if isStatic, owner == localeOwner {
        if name == "getDefault", descriptor == "()Ljava/util/Locale;" { return true }
        if name == "getDefault", descriptor == "(Ljava/util/Locale$Category;)Ljava/util/Locale;" {
            return true
        }
    }
    if !isStatic, owner == localeOwner {
        switch (name, descriptor) {
        case ("getLanguage", "()Ljava/lang/String;"), ("getCountry", "()Ljava/lang/String;"),
            ("getVariant", "()Ljava/lang/String;"), ("toString", "()Ljava/lang/String;"):
            return true
        default:
            break
        }
    }
    // Unsafe addresses a packed byte[]; this runtime's byte[] is stride 4.
    // The digit loop stays upstream and calls this store.
    if isStatic, owner == "jdk/internal/util/DecimalDigits",
        name == "uncheckedPutCharLatin1", descriptor == "([BII)V" {
        return true
    }
    // VM access bridges. Callers that need the real object fail when they
    // use it; DecimalDigits.<clinit> only stores them for the Unsafe writers
    // this runtime replaces.
    if isStatic, owner == "jdk/internal/access/SharedSecrets", name == "getJavaLangAccess",
        descriptor == "()Ljdk/internal/access/JavaLangAccess;" {
        return true
    }
    if isStatic, owner == "jdk/internal/misc/Unsafe", name == "getUnsafe",
        descriptor == "()Ljdk/internal/misc/Unsafe;" {
        return true
    }
    // Native IEEE bit casts. The JDK bodies are native; the slot already
    // holds the bits, so the hook is a reinterpretation, not a library.
    if isStatic, owner == "java/lang/Double" {
        if name == "doubleToRawLongBits", descriptor == "(D)J" { return true }
        if name == "longBitsToDouble", descriptor == "(J)D" { return true }
    }
    if isStatic, owner == "java/lang/Float" {
        if name == "floatToRawIntBits", descriptor == "(F)I" { return true }
        if name == "intBitsToFloat", descriptor == "(I)F" { return true }
    }
    // The JDK defines these to the last bit, and has them in Java.
    if isLoaded, isStatic, isJavaMath(owner: owner, name: name) { return false }
    // The platform's library has the others.
    if isStatic, owner == "java/lang/Math" || owner == "java/lang/StrictMath" {
        if (name == "floor" || name == "ceil" || name == "log"), descriptor == "(D)D" { return true }
        if name == "abs", descriptor == "(I)I" || descriptor == "(J)J" || descriptor == "(F)F" || descriptor == "(D)D" {
            return true
        }
        if name == "min" || name == "max" {
            return descriptor == "(II)I" || descriptor == "(JJ)J" || descriptor == "(DD)D"
                || descriptor == "(FF)F"
        }
        if name == "sqrt", descriptor == "(D)D" { return true }
        if name == "pow", descriptor == "(DD)D" { return true }
        if name == "round", descriptor == "(D)J" { return true }
        if name == "round", descriptor == "(F)I" { return true }
        if descriptor == "(D)D" {
            switch name {
            case "sin", "cos", "tan", "log10", "exp", "cbrt", "signum", "toRadians", "toDegrees",
                "asin", "acos", "atan", "sinh", "cosh", "tanh":
                return true
            default: break
            }
        }
        if (name == "hypot" || name == "atan2"), descriptor == "(DD)D" { return true }
        if name == "signum", descriptor == "(F)F" { return true }
        if name == "copySign", descriptor == "(DD)D" { return true }
        if name == "scalb", descriptor == "(DI)D" { return true }
        if (name == "floorDiv" || name == "floorMod"),
            descriptor == "(II)I" || descriptor == "(JJ)J" {
            return true
        }
        if name == "multiplyExact", descriptor == "(II)I" || descriptor == "(JJ)J" { return true }
        if (name == "addExact" || name == "subtractExact"),
            descriptor == "(II)I" || descriptor == "(JJ)J" {
            return true
        }
        if name == "toIntExact", descriptor == "(J)I" { return true }
        if name == "absExact", descriptor == "(I)I" || descriptor == "(J)J" { return true }
        if (name == "incrementExact" || name == "decrementExact" || name == "negateExact"),
            descriptor == "(I)I" || descriptor == "(J)J" {
            return true
        }
        if (name == "ceilDiv" || name == "ceilMod"), descriptor == "(II)I" { return true }
        if name == "clamp", descriptor == "(JII)I" { return true }
        if name == "copySign", descriptor == "(FF)F" { return true }
        if (name == "rint" || name == "ulp" || name == "nextUp" || name == "nextDown"),
            descriptor == "(D)D" {
            return true
        }
        if name == "getExponent", descriptor == "(D)I" { return true }
        if name == "nextAfter", descriptor == "(DD)D" { return true }
        if name == "fma", descriptor == "(DDD)D" || descriptor == "(FFF)F" { return true }
        if name == "IEEEremainder", descriptor == "(DD)D" { return true }
        if name == "min" || name == "max", descriptor == "(FF)F" { return true }
        if name == "clamp", descriptor == "(JJJ)J" || descriptor == "(DDD)D" || descriptor == "(FFF)F" {
            return true
        }
        if (name == "floorDiv" || name == "ceilDiv"),
            descriptor == "(JI)J" || descriptor == "(JJ)J" {
            return true
        }
        if (name == "floorMod" || name == "ceilMod"),
            descriptor == "(JI)I" || descriptor == "(JJ)J" {
            return true
        }
        if name == "multiplyExact", descriptor == "(JI)J" { return true }
        if name == "multiplyFull", descriptor == "(II)J" { return true }
        if name == "multiplyHigh", descriptor == "(JJ)J" { return true }
        if name == "divideExact", descriptor == "(II)I" || descriptor == "(JJ)J" { return true }
        if name == "floorDivExact" || name == "ceilDivExact", descriptor == "(II)I" { return true }
        if name == "ulp", descriptor == "(F)F" { return true }
    }
    // BigDecimal.layoutChars calls this on a null JavaLangAccess. The
    // bytes are the same Latin-1 representation as String.newStringWithLatin1Bytes.
    if !isStatic, trustedListFactory(owner: owner, name: name, descriptor: descriptor) != nil { return true }
    if !isStatic, owner == "jdk/internal/access/JavaLangAccess" {
        if name == "uncheckedNewStringWithLatin1Bytes", descriptor == "([B)Ljava/lang/String;" {
            return true
        }
        if name == "newStringNoRepl" { return true }
        // Packed UTF-16 is the JDK coder layout. These calls throw; the
        // Latin-1 arm of the caller is ordinary bytecode.
        if name == "uncheckedPutCharUTF16", descriptor == "([BII)V" { return true }
        if name == "uncheckedGetUTF16Char", descriptor == "([BI)C" { return true }
        // StringJoiner.toString. The pieces are already Spacebound strings.
        if name == "join",
            descriptor == "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;[Ljava/lang/String;I)Ljava/lang/String;" {
            return true
        }
    }
    // Arrays route toString/hashCode/equals to the same defaults.
    if !isStatic, owner.hasPrefix("["), name == "toString", descriptor == "()Ljava/lang/String;" {
        return true
    }
    if !isStatic, owner.hasPrefix("["), name == "hashCode", descriptor == "()I" {
        return true
    }
    if !isStatic, owner.hasPrefix("["), name == "equals", descriptor == "(Ljava/lang/Object;)Z" {
        return true
    }
    // Array clone is a shallow copy of this runtime's header and payload.
    // Calendar.clone stays unsupported.
    if !isStatic, owner.hasPrefix("["), name == "clone", descriptor == "()Ljava/lang/Object;" {
        return true
    }
    // Object.getClass is the class token. Interface calls (TemporalAccessor)
    // use the same header pointer.
    if !isStatic, name == "getClass", descriptor == "()Ljava/lang/Class;" { return true }
    if isStatic, owner == "java/lang/Integer", name == "toString", descriptor == "(II)Ljava/lang/String;" {
        return true
    }
    if isStatic, owner == "java/lang/Integer",
        name == "lowestOneBit" || name == "numberOfTrailingZeros" || name == "hashCode",
        descriptor == "(I)I" {
        return true
    }
    if isStatic, owner == "java/lang/Integer", name == "valueOf",
        descriptor == "(Ljava/lang/String;I)Ljava/lang/Integer;" {
        return true
    }
    if !isStatic, owner == "java/lang/Integer" {
        if name == "compareTo", descriptor == "(Ljava/lang/Integer;)I" { return true }
        if name == "byteValue", descriptor == "()B" { return true }
        if name == "shortValue", descriptor == "()S" { return true }
        if name == "longValue", descriptor == "()J" { return true }
        if name == "floatValue", descriptor == "()F" { return true }
        if name == "doubleValue", descriptor == "()D" { return true }
        if name == "toString", descriptor == "()Ljava/lang/String;" { return true }
    }
    if isStatic, owner == "java/lang/Long" {
        if name == "toString", descriptor == "(JI)Ljava/lang/String;" { return true }
        if name == "toOctalString" || name == "toBinaryString", descriptor == "(J)Ljava/lang/String;" {
            return true
        }
        if name == "parseUnsignedLong", descriptor == "(Ljava/lang/String;I)J" { return true }
        if name == "valueOf",
            descriptor == "(Ljava/lang/String;)Ljava/lang/Long;"
                || descriptor == "(Ljava/lang/String;I)Ljava/lang/Long;" {
            return true
        }
        if name == "decode", descriptor == "(Ljava/lang/String;)Ljava/lang/Long;" { return true }
        if name == "compare", descriptor == "(JJ)I" { return true }
        if name == "highestOneBit" || name == "lowestOneBit", descriptor == "(J)J" { return true }
        if name == "numberOfLeadingZeros" || name == "numberOfTrailingZeros" || name == "signum"
            || name == "hashCode", descriptor == "(J)I" {
            return true
        }
        if name == "rotateLeft" || name == "rotateRight", descriptor == "(JI)J" { return true }
        if name == "reverseBytes", descriptor == "(J)J" { return true }
        if name == "sum" || name == "max" || name == "min" || name == "divideUnsigned"
            || name == "remainderUnsigned", descriptor == "(JJ)J" {
            return true
        }
    }
    if isStatic, owner == "java/lang/Byte", name == "parseByte", descriptor == "(Ljava/lang/String;)B" {
        return true
    }
    if isStatic, owner == "java/lang/Byte", name == "toUnsignedInt", descriptor == "(B)I" { return true }
    if isStatic, owner == "java/lang/Short", name == "parseShort", descriptor == "(Ljava/lang/String;)S" {
        return true
    }
    if isStatic, owner == "java/lang/Short", name == "toUnsignedInt", descriptor == "(S)I" { return true }
    if isStatic, owner == "java/lang/Float", name == "compare", descriptor == "(FF)I" { return true }
    if isStatic, owner == "java/lang/Boolean", name == "getBoolean", descriptor == "(Ljava/lang/String;)Z" {
        return true
    }
    if isStatic, owner == "java/util/Objects", name == "deepEquals",
        descriptor == "(Ljava/lang/Object;Ljava/lang/Object;)Z" {
        return true
    }
    if isStatic, owner == "java/util/Objects", name == "requireNonNullElseGet",
        descriptor == "(Ljava/lang/Object;Ljava/util/function/Supplier;)Ljava/lang/Object;" {
        return true
    }
    if isStatic, owner == "java/util/Objects", name == "requireNonNull",
        descriptor == "(Ljava/lang/Object;Ljava/util/function/Supplier;)Ljava/lang/Object;" {
        return true
    }
    if isStatic, owner == "java/util/Objects", name == "checkIndex", descriptor == "(JJ)J" {
        return true
    }
    return false
}

/// Runtime metadata for a JDK superclass that is not compiled on
/// `--no-default-jdk`. The super link is what makes `catch`, `instanceof`,
/// and throwable `toString` see a user subclass of these classes.
public func builtinUnloadedSuperMeta(_ superName: String) -> String? {
    switch superName {
    case "java/lang/Object": return "spacebound_Object_class"
    case "java/lang/Enum": return "spacebound_Enum_class"
    case "java/lang/Throwable": return "spacebound_Throwable_class"
    case "java/lang/Exception": return "spacebound_Exception_class"
    case "java/lang/RuntimeException": return "spacebound_RuntimeException_class"
    case "java/lang/ExceptionInInitializerError": return "spacebound_ExceptionInInitializerError_class"
    case "java/lang/NoClassDefFoundError": return "spacebound_NoClassDefFoundError_class"
    case "java/lang/LinkageError": return "spacebound_LinkageError_class"
    case "java/lang/Error": return "spacebound_Error_class"
    case "java/lang/IllegalArgumentException": return "spacebound_IllegalArgumentException_class"
    case "java/lang/IllegalStateException": return "spacebound_IllegalStateException_class"
    case "java/lang/UnsupportedOperationException": return "spacebound_UnsupportedOperationException_class"
    case "java/lang/NullPointerException": return "spacebound_NullPointerException_class"
    case "java/lang/ArithmeticException": return "spacebound_ArithmeticException_class"
    case "java/lang/ArrayIndexOutOfBoundsException": return "spacebound_ArrayIndexOutOfBoundsException_class"
    case "java/lang/IndexOutOfBoundsException": return "spacebound_IndexOutOfBoundsException_class"
    case "java/lang/StringIndexOutOfBoundsException": return "spacebound_StringIndexOutOfBoundsException_class"
    case "java/lang/NegativeArraySizeException": return "spacebound_NegativeArraySizeException_class"
    case "java/lang/ClassCastException": return "spacebound_ClassCastException_class"
    case "java/lang/ArrayStoreException": return "spacebound_ArrayStoreException_class"
    case "java/lang/NumberFormatException": return "spacebound_NumberFormatException_class"
    case "java/lang/AssertionError": return "spacebound_AssertionError_class"
    case "java/lang/InternalError": return "spacebound_InternalError_class"
    case "java/lang/OutOfMemoryError": return "spacebound_OutOfMemoryError_class"
    case "java/lang/StackOverflowError": return "spacebound_StackOverflowError_class"
    case "java/lang/VirtualMachineError": return "spacebound_VirtualMachineError_class"
    case "java/lang/MatchException": return "spacebound_MatchException_class"
    case "java/io/IOException": return "spacebound_IOException_class"
    case "java/lang/InterruptedException": return "spacebound_InterruptedException_class"
    case "java/io/InterruptedIOException": return "spacebound_InterruptedIOException_class"
    case "java/net/SocketTimeoutException": return "spacebound_SocketTimeoutException_class"
    case "java/lang/ClassNotFoundException": return "spacebound_ClassNotFoundException_class"
    case "java/lang/NoSuchMethodException": return "spacebound_NoSuchMethodException_class"
    case "java/io/UnsupportedEncodingException": return "spacebound_UnsupportedEncodingException_class"
    default: return nil
    }
}

/// Exception classes with intrinsic construction (`new` + `<init>`).
public func isIntrinsicException(_ owner: String) -> Bool {
    switch owner {
    case "java/lang/Throwable", "java/lang/Exception",
        "java/lang/ExceptionInInitializerError",
        "java/lang/RuntimeException", "java/lang/IllegalArgumentException",
        "java/lang/IllegalStateException", "java/lang/UnsupportedOperationException",
        "java/lang/NullPointerException", "java/lang/ArithmeticException",
        "java/lang/ArrayIndexOutOfBoundsException", "java/lang/NegativeArraySizeException",
        "java/lang/ClassCastException", "java/lang/ArrayStoreException",
        "java/lang/IndexOutOfBoundsException",
        "java/lang/StringIndexOutOfBoundsException",
        "java/lang/NumberFormatException",
        "java/lang/AssertionError",
        "java/lang/Error",
        "java/lang/InternalError",
        "java/lang/OutOfMemoryError",
        "java/lang/StackOverflowError",
        "java/lang/MatchException",
        "java/io/IOException",
        "java/io/InterruptedIOException",
        "java/net/SocketTimeoutException",
        "java/lang/InterruptedException",
        "java/util/NoSuchElementException",
        "java/io/UnsupportedEncodingException",
        invocationTargetException:
        return true
    default:
        return false
    }
}

/// True when `className` is `Throwable` or extends it. A chain that leaves the
/// loaded classes at an exception the runtime does not know still counts.
public func isThrowableClass(_ className: String, hierarchy: ClassHierarchy) -> Bool {
    hierarchy.superclassChain(of: className).contains { name in
        isIntrinsicException(name)
            || !hierarchy.isLoaded(name) && isPlatformClassName(name)
                && (name.hasSuffix("Exception") || name.hasSuffix("Error"))
    }
}

/// True when `className` extends `java/lang/Enum` (super chain from classfiles).
public func inheritsFromEnum(_ className: String, hierarchy: ClassHierarchy) -> Bool {
    var current: String? = className
    var seen = Set<String>()
    while let cls = current, seen.insert(cls).inserted {
        if cls == "java/lang/Enum" { return true }
        current = hierarchy.classes[cls]?.superClass
    }
    return false
}

/// JVM `ACC_ENUM` or enum subclass present in the compile-time hierarchy.
public func isEnumClass(_ name: String, hierarchy: ClassHierarchy) -> Bool {
    guard let cf = hierarchy.classes[name] else { return false }
    if cf.accessFlags & 0x4000 != 0 {
        return true
    }
    return inheritsFromEnum(name, hierarchy: hierarchy)
}

/// Binary names of enum types compiled in this image (for static resolution).
public func enumClassNames(classes: [String: ClassFile]) -> Set<String> {
    let hierarchy = ClassHierarchy(classes: classes)
    return Set(classes.keys.filter { isEnumClass($0, hierarchy: hierarchy) })
}

/// Static constants of an enum: public `LMyEnum;` fields in declaration order.
public func enumConstantFields(of classFile: ClassFile) -> [(name: String, ordinal: Int)] {
    var out: [(String, Int)] = []
    var ordinal = 0
    for field in classFile.fields {
        guard field.accessFlags & 0x0008 != 0 else { continue }
        guard field.descriptor == "L\(classFile.thisClass);" else { continue }
        if field.name.hasPrefix("$") || field.name == "ENUM$VALUES" { continue }
        out.append((field.name, ordinal))
        ordinal += 1
    }
    return out
}

/// Wrapper types with runtime `getstatic` / `valueOf` hooks (no full JDK class bodies).
/// JDK collections static singletons without admitting `Collections` bodies.
public let unloadedCollectionsStatics: Set<String> = [
    "EMPTY_LIST", "EMPTY_SET", "EMPTY_MAP",
]

/// `java.util.logging.Level` static finals without admitting the JDK class.
public let loggingLevelStatics: Set<String> = [
    "OFF", "SEVERE", "WARNING", "INFO", "CONFIG", "FINE", "FINER", "FINEST", "ALL",
]

public let loggingLevelOwner = "java/util/logging/Level"

public let localeOwner = "java/util/Locale"

public let localeStatics: Set<String> = [
    "ROOT", "ENGLISH", "FRENCH", "GERMAN", "ITALIAN", "JAPANESE", "KOREAN", "CHINESE",
    "SIMPLIFIED_CHINESE", "TRADITIONAL_CHINESE", "FRANCE", "GERMANY", "ITALY", "JAPAN", "KOREA",
    "UK", "US", "CANADA", "CANADA_FRENCH", "CHINA", "PRC", "TAIWAN",
]

public let localeCharStatics: Set<String> = [
    "PRIVATE_USE_EXTENSION", "UNICODE_LOCALE_EXTENSION",
]

public let unloadedWrapperBinaries: Set<String> = [
    "java/lang/Integer",
    "java/lang/Long",
    "java/lang/Byte",
    "java/lang/Short",
    "java/lang/Character",
    "java/lang/Float",
    "java/lang/Double",
    "java/lang/Boolean",
]

/// JDK enums reached by `getstatic` without admitting the whole class (builtin table).
public let unloadedEnumBinaries: Set<String> = [
    "java/util/concurrent/TimeUnit",
    "java/time/format/FormatStyle",
    "java/time/temporal/ChronoUnit",
    "java/lang/reflect/AccessFlag",
    "java/lang/StackWalker$Option",
    "java/util/Locale$Category",
]

// MARK: - Per-build codegen memo

/// Shared, lock-protected memo for derived codegen values that many call
/// sites ask for repeatedly: class layouts and (through JvmType) parsed
/// method descriptors. One instance is copied with `CodegenContext` into
/// every module task.
final class CodegenMemo: @unchecked Sendable {
    struct LayoutValue {
        let fields: [String: FieldLayout]
        let size: Int
    }

    private struct IntrinsicKey: Hashable {
        let owner: String
        let name: String
        let descriptor: String
        let isStatic: Bool
        let isLoaded: Bool
    }

    private struct FunctionKey: Hashable {
        let owner: String
        let name: String
        let descriptor: String
        let isStatic: Bool
    }

    private let lock = NSLock()
    private var layouts: [String: LayoutValue] = [:]
    private var referenceOffsetsMemo: [String: [Int]?] = [:]
    private var weakOffsetsMemo: [String: (referent: Int, queue: Int, soft: Bool)?] = [:]
    private var intrinsicMemo: [IntrinsicKey: Bool] = [:]
    private var platformHookMemo: [FunctionKey: Bool] = [:]
    private var runtimeFunctionMemo: [FunctionKey: String] = [:]
    private var runtimeFunctionMisses: Set<FunctionKey> = []

    func intrinsic(
        owner: String, name: String, descriptor: String, isStatic: Bool, isLoaded: Bool = false
    ) -> Bool {
        let key = IntrinsicKey(
            owner: owner, name: name, descriptor: descriptor, isStatic: isStatic, isLoaded: isLoaded)
        lock.lock()
        if let cached = intrinsicMemo[key] { lock.unlock(); return cached }
        lock.unlock()
        let value = isIntrinsic(
            owner: owner, name: name, descriptor: descriptor, isStatic: isStatic, isLoaded: isLoaded)
        lock.lock()
        intrinsicMemo[key] = value
        lock.unlock()
        return value
    }

    func platformHook(owner: String, name: String, descriptor: String, isStatic: Bool) -> Bool {
        let key = FunctionKey(owner: owner, name: name, descriptor: descriptor, isStatic: isStatic)
        lock.lock()
        if let cached = platformHookMemo[key] { lock.unlock(); return cached }
        lock.unlock()
        let value = isPlatformHook(owner: owner, name: name, descriptor: descriptor, isStatic: isStatic)
        lock.lock()
        platformHookMemo[key] = value
        lock.unlock()
        return value
    }

    func runtimeHookFunction(
        owner: String, name: String, descriptor: String, isStatic: Bool
    ) -> String? {
        let key = FunctionKey(owner: owner, name: name, descriptor: descriptor, isStatic: isStatic)
        lock.lock()
        if let cached = runtimeFunctionMemo[key] { lock.unlock(); return cached }
        if runtimeFunctionMisses.contains(key) { lock.unlock(); return nil }
        lock.unlock()
        let value = runtimeFunction(
            owner: owner, name: name, descriptor: descriptor, isStatic: isStatic)
        lock.lock()
        if let value { runtimeFunctionMemo[key] = value } else { runtimeFunctionMisses.insert(key) }
        lock.unlock()
        return value
    }

    func layout(of className: String) -> LayoutValue? {
        lock.lock()
        defer { lock.unlock() }
        return layouts[className]
    }

    func storeLayout(of className: String, _ value: LayoutValue) {
        lock.lock()
        layouts[className] = value
        lock.unlock()
    }

    func referenceOffsets(of className: String) -> (found: Bool, value: [Int]?) {
        lock.lock()
        defer { lock.unlock() }
        if let keyed = referenceOffsetsMemo.index(forKey: className) {
            return (true, referenceOffsetsMemo[keyed].value)
        }
        return (false, nil)
    }

    func storeReferenceOffsets(of className: String, _ value: [Int]?) {
        lock.lock()
        referenceOffsetsMemo[className] = value
        lock.unlock()
    }

    func weakOffsets(of className: String) -> (found: Bool, value: (referent: Int, queue: Int, soft: Bool)?) {
        lock.lock()
        defer { lock.unlock() }
        if let keyed = weakOffsetsMemo.index(forKey: className) {
            return (true, weakOffsetsMemo[keyed].value)
        }
        return (false, nil)
    }

    func storeWeakOffsets(of className: String, _ value: (referent: Int, queue: Int, soft: Bool)?) {
        lock.lock()
        weakOffsetsMemo[className] = value
        lock.unlock()
    }
}

/// Instance layout with per-build memoization. The memo key is the class
/// name; the hierarchy and context are immutable for one CodegenContext.
func cachedInstanceLayout(
    of className: String, hierarchy: ClassHierarchy, context: MethodContext, memo: CodegenMemo
) throws -> (fields: [String: FieldLayout], size: Int) {
    if let cached = memo.layout(of: className) { return (cached.fields, cached.size) }
    let value = try instanceLayout(of: className, hierarchy: hierarchy, context: context)
    memo.storeLayout(of: className, CodegenMemo.LayoutValue(fields: value.fields, size: value.size))
    return value
}

// MARK: - Instance layout

/// One instance field's codegen layout.
public struct FieldLayout: Sendable {
    public let byteOffset: Int
    public let llvmType: String // i8, i16, i32, i64, or ptr
    public let type: JvmType
}

/// Instance layout: 8-byte header (class pointer), superclass fields
/// first, declaration order within a class, natural alignment, size
/// rounded up to 8. Float fields are 4-byte IEEE bits; double fields
/// are 8-byte IEEE bits. Code generation asks `MethodEmitter.layout(of:)`
/// or `ModuleGen.layout(of:)` instead, which note the class as one that
/// the module depends on.
public func instanceLayout(
    of className: String, hierarchy: ClassHierarchy, context: MethodContext
) throws -> (fields: [String: FieldLayout], size: Int) {
    // Chain from the root down to the class.
    var chain: [String] = []
    var current: String? = className
    while let cls = current {
        chain.append(cls)
        current = hierarchy.superclassName(of: cls)
    }
    var fields: [String: FieldLayout] = [:]
    var offset = 8
    // The runtime reads and writes an enum's name and ordinal at fixed offsets
    // (`spacebound_enum_init`), whether or not `java.lang.Enum` is loaded.
    if inheritsFromEnum(className, hierarchy: hierarchy) {
        fields["java/lang/Enum.name:Ljava/lang/String;"] = FieldLayout(
            byteOffset: 8, llvmType: "ptr", type: .object("java/lang/String"))
        fields["java/lang/Enum.ordinal:I"] = FieldLayout(
            byteOffset: 16, llvmType: "i32", type: .int)
        offset = 24
    }
    for cls in chain.reversed() {
        if cls == threadOwner {
            offset = threadObjectSize
            continue
        }
        guard let classFile = hierarchy.classes[cls] else { continue }
        for field in classFile.fields where field.accessFlags & 0x0008 == 0 {
            // A default build loads `Enum` from the JDK. Its own bodies must
            // use the runtime's slots, not a second copy after them.
            let key = "\(field.name):\(field.descriptor)"
            if cls == "java/lang/Enum", let slot = fields["java/lang/Enum.\(key)"] {
                fields[key] = slot
                continue
            }
            let type: JvmType
            do {
                type = try parseFieldDescriptor(field.descriptor)
            } catch {
                throw UnsupportedDiagnostic(
                    context: context, offset: nil,
                    message: "malformed field descriptor `\(field.descriptor)`")
            }
            let memory = MemoryType(field.descriptor)
            let size = memory.bytes
            offset = (offset + size - 1) / size * size
            fields[key] = FieldLayout(
                byteOffset: offset, llvmType: memory.stored, type: type)
            offset += size
        }
    }
    return (fields, (offset + 7) / 8 * 8)
}

/// Byte offsets of the reference fields of an instance, for the garbage
/// collector. Nil when part of the layout is unknown here (a superclass
/// that is not loaded can keep runtime data in the object), so the
/// collector must treat every word as a possible reference.
public func referenceOffsets(of className: String, hierarchy: ClassHierarchy) -> [Int]? {
    referenceOffsets(of: className, hierarchy: hierarchy, memo: nil)
}

func referenceOffsets(
    of className: String, hierarchy: ClassHierarchy, memo: CodegenMemo?
) -> [Int]? {
    if let memo {
        let cached = memo.referenceOffsets(of: className)
        if cached.found { return cached.value }
    }
    func compute() -> [Int]? {
        if hierarchy.superclassChain(of: className).contains(threadOwner) { return nil }
        let context = MethodContext(className: className, methodName: "", descriptor: "")
        // A layout is keyed by field name, so a field that hides an inherited
        // one replaces it there. Asking every superclass as well finds both.
        var offsets = Set<Int>()
        var current: String? = className
        while let cls = current, cls != "java/lang/Object", cls != "java/lang/Enum" {
            guard hierarchy.isLoaded(cls) else { return nil }
            let layout: (fields: [String: FieldLayout], size: Int)
            if let memo, let cached = memo.layout(of: cls) {
                layout = (cached.fields, cached.size)
            } else if let computed = try? instanceLayout(of: cls, hierarchy: hierarchy, context: context) {
                if let memo {
                    memo.storeLayout(
                        of: cls,
                        CodegenMemo.LayoutValue(fields: computed.fields, size: computed.size))
                }
                layout = computed
            } else {
                return nil
            }
            offsets.formUnion(layout.fields.values.filter { $0.llvmType == "ptr" }.map(\.byteOffset))
            current = hierarchy.superclassName(of: cls)
        }
        return offsets.sorted()
    }
    let result = compute()
    memo?.storeReferenceOffsets(of: className, result)
    return result
}

/// Set in the count of a soft reference's map before it is negated:
/// SPACEBOUND_GC_REFS_SOFT in spacebound_runtime.c.
let softReferenceFlag = 0x4000_0000

/// Where the collector finds the referent and the queue of a weak, soft or
/// phantom reference, or nil for any other class. The collector treats a soft
/// reference as strong except in the collection that clears them before it
/// reports OutOfMemoryError.
func weakReferenceOffsets(
    of className: String, hierarchy: ClassHierarchy, memo: CodegenMemo? = nil
) -> (referent: Int, queue: Int, soft: Bool)? {
    if let memo {
        let cached = memo.weakOffsets(of: className)
        if cached.found { return cached.value }
    }
    let chain = hierarchy.superclassChain(of: className)
    guard chain.contains(referenceOwner) else {
        memo?.storeWeakOffsets(of: className, nil)
        return nil
    }
    let context = MethodContext(className: referenceOwner, methodName: "", descriptor: "")
    let layout: (fields: [String: FieldLayout], size: Int)
    if let memo, let cached = memo.layout(of: referenceOwner) {
        layout = (cached.fields, cached.size)
    } else if let computed = try? instanceLayout(of: referenceOwner, hierarchy: hierarchy, context: context) {
        if let memo {
            memo.storeLayout(
                of: referenceOwner,
                CodegenMemo.LayoutValue(fields: computed.fields, size: computed.size))
        }
        layout = computed
    } else {
        memo?.storeWeakOffsets(of: className, nil)
        return nil
    }
    guard let referent = layout.fields["referent:Ljava/lang/Object;"],
        let queue = layout.fields["queue:Ljava/lang/ref/ReferenceQueue;"]
    else {
        memo?.storeWeakOffsets(of: className, nil)
        return nil
    }
    let result = (referent.byteOffset, queue.byteOffset, chain.contains("java/lang/ref/SoftReference"))
    memo?.storeWeakOffsets(of: className, result)
    return result
}

// MARK: - Vtable numbering

/// Global slot assignment for every virtual/interface method signature in
/// loaded code: sorted (name, descriptor) pairs. Deterministic, shared by
/// every module, so subclass and superclass vtables agree on indices.
///
/// `reserved` seeds the table: precompiled libraries were compiled with
/// their own tables, so consumers reproduce those slots first (in `--lib`
/// order, deduplicated), then append new methods. Libraries must be built
/// in dependency order with their deps' metadata, or independently-assigned
/// slots collide. `libraries` names their classes; see `packageSlots`.
public func vtableSlots(
    classes: [String: ClassFile], reserved: [(name: String, descriptor: String)] = [],
    libraries: Set<String> = []
) -> [(name: String, descriptor: String)] {
    var seen = Set<String>()
    var out: [(String, String)] = []
    for slot in reserved {
        let key = "\(slot.name)\n\(slot.descriptor)"
        if seen.insert(key).inserted {
            out.append((slot.name, slot.descriptor))
        }
    }
    var fresh: [(String, String)] = []
    for classFile in classes.values {
        for method in classFile.methods {
            if method.accessFlags & 0x0008 != 0 { continue } // static
            if method.accessFlags & 0x0002 != 0 { continue } // private: direct calls
            if method.name == "<init>" || method.name == "<clinit>" { continue }
            let key = "\(method.name)\n\(method.descriptor)"
            if seen.insert(key).inserted {
                fresh.append((method.name, method.descriptor))
            }
        }
    }
    for slot in packageSlots(classes: classes, libraries: libraries)
    where seen.insert("\(slot.name)\n\(slot.descriptor)").inserted {
        fresh.append(slot)
    }
    fresh.sort(by: { (a: (name: String, descriptor: String), b: (name: String, descriptor: String)) -> Bool in
        if a.name != b.name {
            return a.name < b.name
        }
        return a.descriptor < b.descriptor
    })
    // SAM slots for metafactory closures. Appended after the sorted
    // methods so a library's existing indices do not move. A signature
    // already declared by a loaded interface keeps that earlier slot.
    var sams: [(String, String)] = []
    for classFile in classes.values {
        for method in classFile.methods {
            guard let code = method.code else { continue }
            for insn in code.instructions where insn.opcode == .invokedynamic {
                guard case .invokeDynamic(let index) = insn.operand else { continue }
                guard case .site(let site) = parseLambdaMetafactory(
                    classFile: classFile, invokeDynamicIndex: index)
                else { continue }
                for site in [site] + site.bridges {
                    let key = "\(site.samName)\n\(site.samDescriptor)"
                    if seen.insert(key).inserted {
                        sams.append((site.samName, site.samDescriptor))
                    }
                }
            }
        }
    }
    sams.sort(by: { (a: (name: String, descriptor: String), b: (name: String, descriptor: String)) -> Bool in
        if a.name != b.name {
            return a.name < b.name
        }
        return a.descriptor < b.descriptor
    })
    return out + fresh + sams
}

/// Mangled name of the runtime default for an unimplemented slot, if any.
public func vtableDefault(name: String, descriptor: String) -> String? {
    if name == "toString", descriptor == "()Ljava/lang/String;" {
        return "spacebound_object_tostring"
    }
    if name == "hashCode", descriptor == "()I" {
        return "spacebound_object_hash"
    }
    if name == "equals", descriptor == "(Ljava/lang/Object;)Z" {
        return "spacebound_object_equals"
    }
    return nil
}

/// A constructor that makes its message of an index.
func isIndexConstructor(owner: String, descriptor: String) -> Bool {
    switch descriptor {
    case "(I)V":
        return [
            "java/lang/IndexOutOfBoundsException", "java/lang/ArrayIndexOutOfBoundsException",
            "java/lang/StringIndexOutOfBoundsException",
        ].contains(owner)
    case "(J)V": return owner == "java/lang/IndexOutOfBoundsException"
    default: return false
    }
}

/// The bytes of an element, by the name of the constant that `Unsafe` has for
/// it. For builds without that class.
func arrayScale(constant name: String) -> Int? {
    switch name {
    case "ARRAY_BOOLEAN_INDEX_SCALE", "ARRAY_BYTE_INDEX_SCALE": return 1
    case "ARRAY_CHAR_INDEX_SCALE", "ARRAY_SHORT_INDEX_SCALE": return 2
    case "ARRAY_FLOAT_INDEX_SCALE", "ARRAY_INT_INDEX_SCALE": return 4
    case "ARRAY_DOUBLE_INDEX_SCALE", "ARRAY_LONG_INDEX_SCALE", "ARRAY_OBJECT_INDEX_SCALE": return 8
    default: return nil
    }
}
