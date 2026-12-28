import Analysis
import ClassFile

/// JDK methods that are one call to a runtime function with the same
/// arguments: native methods of streams and files, reflection and atomic
/// objects, which the runtime implements, the parts of `java.net.URI` that go through charset
/// encoders, and the parts of `java.util.Formatter` that go through locale data.
func runtimeFunction(owner: String, name: String, descriptor: String, isStatic: Bool) -> String? {
    switch (owner, name, descriptor, isStatic) {
    case ("java/net/URI", "quote", "(Ljava/lang/String;JJ)Ljava/lang/String;", true):
        return "spacebound_uri_quote"
    case ("java/net/URI", "decode", "(Ljava/lang/String;Z)Ljava/lang/String;", true):
        return "spacebound_uri_decode"
    case ("java/lang/Character", "isISOControl", "(C)Z", true),
        ("java/lang/Character", "isISOControl", "(I)Z", true):
        return "spacebound_character_is_iso_control"
    case ("java/lang/Character", "toString", "()Ljava/lang/String;", false):
        return "spacebound_default_tostring"
    case ("java/lang/Character", "isValidCodePoint", "(I)Z", true):
        return "spacebound_character_is_code_point"
    case ("java/lang/Character", "highSurrogate", "(I)C", true): return "spacebound_character_high_surrogate"
    case ("java/lang/Character", "lowSurrogate", "(I)C", true): return "spacebound_character_low_surrogate"
    case ("java/lang/Character", "isHighSurrogate", "(C)Z", true):
        return "spacebound_character_is_high_surrogate"
    case ("java/lang/Character", "isLowSurrogate", "(C)Z", true): return "spacebound_character_is_low_surrogate"
    case ("java/lang/Character", "toCodePoint", "(CC)I", true): return "spacebound_character_to_code_point"
    case ("jdk/internal/reflect/Reflection", "getClassAccessFlags", _, true): return "spacebound_class_access_flags"
    case ("jdk/internal/reflect/Reflection", "areNestMates", _, true): return "spacebound_class_are_nest_mates"
    case ("jdk/internal/util/ArraysSupport", "vectorizedHashCode", _, true): return "spacebound_vectorized_hash"
    case ("jdk/internal/util/ArraysSupport", "utf16hashCode", _, true): return "spacebound_utf16_hash"
    case ("java/lang/Thread", "holdsLock", "(Ljava/lang/Object;)Z", true): return "spacebound_thread_holds_lock"
    case ("java/lang/ExceptionInInitializerError", "getException", "()Ljava/lang/Throwable;", false):
        return "spacebound_initializer_error_cause"
    case ("java/lang/Object", "clone", "()Ljava/lang/Object;", false): return "spacebound_object_clone"
    case ("org/springframework/objenesis/SpringObjenesis", "newInstance", "(Ljava/lang/Class;Z)Ljava/lang/Object;", false):
        return "spacebound_instance_without_constructor"
    case ("java/io/ObjectInputStream", "allocateInstance", "(Ljava/lang/Class;)Ljava/lang/Object;", true):
        return "spacebound_serialization_allocate"
    case ("java/io/ObjectOutputStream", "serializationHooks", "(Ljava/lang/Class;)I", true),
        ("java/io/ObjectInputStream", "serializationHooks", "(Ljava/lang/Class;)I", true):
        return "spacebound_serialization_hooks"
    case ("java/io/ObjectOutputStream", "serializationOwnHooks", "(Ljava/lang/Class;)I", true),
        ("java/io/ObjectInputStream", "serializationOwnHooks", "(Ljava/lang/Class;)I", true),
        ("java/io/ObjectStreamClass", "serializationOwnHooks", "(Ljava/lang/Class;)I", true):
        return "spacebound_serialization_own_hooks"
    case ("java/io/ObjectOutputStream", "invokeSerializationHook",
        "(Ljava/lang/Class;Ljava/lang/Object;ILjava/lang/Object;)Ljava/lang/Object;", true),
        ("java/io/ObjectInputStream", "invokeSerializationHook",
        "(Ljava/lang/Class;Ljava/lang/Object;ILjava/lang/Object;)Ljava/lang/Object;", true):
        return "spacebound_serialization_invoke"
    case ("java/io/ObjectInputStream", "allocateExternalizable", "(Ljava/lang/Class;)Ljava/lang/Object;", true):
        return "spacebound_serialization_allocate_externalizable"
    case ("java/io/ObjectInputStream", "allocateThrowable", "(Ljava/lang/Class;)Ljava/lang/Object;", true):
        return "spacebound_serialization_allocate_throwable"
    case ("java/io/ObjectInputStream", "restoreThrowable",
        "(Ljava/lang/Throwable;Ljava/lang/Object;Ljava/lang/Throwable;[Ljava/lang/Throwable;)V", true):
        return "spacebound_serialization_restore_throwable"
    case ("jdk/internal/access/JavaObjectInputStreamAccess", "checkArray",
        "(Ljava/io/ObjectInputStream;Ljava/lang/Class;I)V", false):
        return "spacebound_serialization_check_array"
    case ("jdk/internal/util/ArraysSupport", "mismatch", "([B[BI)I", true): return "spacebound_bytes_mismatch"
    case ("jdk/internal/reflect/DirectMethodHandleAccessor$NativeAccessor", "invoke0",
        "(Ljava/lang/reflect/Method;Ljava/lang/Object;[Ljava/lang/Object;)Ljava/lang/Object;", true):
        return "spacebound_reflect_method_invoke"
    case ("jdk/internal/reflect/DirectConstructorHandleAccessor$NativeAccessor", "newInstance0",
        "(Ljava/lang/reflect/Constructor;[Ljava/lang/Object;)Ljava/lang/Object;", true):
        return "spacebound_reflect_ctor_newInstance"
    case ("jdk/internal/reflect/NativeMethodAccessorImpl", "invoke0",
        "(Ljava/lang/reflect/Method;Ljava/lang/Object;[Ljava/lang/Object;)Ljava/lang/Object;", true):
        return "spacebound_reflect_method_invoke"
    case ("jdk/internal/reflect/NativeConstructorAccessorImpl", "newInstance0",
        "(Ljava/lang/reflect/Constructor;[Ljava/lang/Object;)Ljava/lang/Object;", true):
        return "spacebound_reflect_ctor_newInstance"
    // UTF-8 unless a property says otherwise, since JDK 18.
    case ("jdk/internal/util/StaticProperty", "fileEncoding", "()Ljava/lang/String;", true):
        return "spacebound_file_encoding"
    case ("java/util/Properties", "getFormattedTimestamp", "()Ljava/lang/String;", true):
        return "spacebound_formatted_timestamp"
    case ("java/util/zip/CRC32", "update", "(II)I", true): return "spacebound_crc32_byte"
    case ("java/lang/Long", "parseLong", "(Ljava/lang/CharSequence;III)J", true):
        return "spacebound_long_parse_range"
    case ("java/lang/Byte", "compare", "(BB)I", true): return "spacebound_byte_compare"
    case ("java/lang/Double", "toHexString", "(D)Ljava/lang/String;", true):
        return "spacebound_double_to_hex"
    case ("java/lang/reflect/Proxy", "isProxyClass", "(Ljava/lang/Class;)Z", true):
        return "spacebound_proxy_is_class"
    case ("java/lang/reflect/Proxy", "getProxyClass",
        "(Ljava/lang/ClassLoader;[Ljava/lang/Class;)Ljava/lang/Class;", true):
        return "spacebound_proxy_class"
    case ("java/lang/reflect/Proxy", "getInvocationHandler", _, true):
        return "spacebound_proxy_invocation_handler"
    case ("java/lang/Float", "valueOf", "(Ljava/lang/String;)Ljava/lang/Float;", true):
        return "spacebound_float_valueof_string"
    case ("java/lang/Double", "valueOf", "(Ljava/lang/String;)Ljava/lang/Double;", true):
        return "spacebound_double_valueof_string"
    // A native image has no class file or constant pool at run time.
    case ("jdk/internal/reflect/ConstantPool", "getSize0", _, false),
        ("jdk/internal/reflect/ConstantPool", "getClassRefIndexAt0", _, false),
        ("jdk/internal/reflect/ConstantPool", "getNameAndTypeRefIndexAt0", _, false),
        ("jdk/internal/reflect/ConstantPool", "getIntAt0", _, false),
        ("jdk/internal/reflect/ConstantPool", "getFloatAt0", _, false),
        ("jdk/internal/reflect/ConstantPool", "getTagAt0", _, false):
        return "spacebound_constant_pool_unsupported_int"
    case ("jdk/internal/reflect/ConstantPool", "getLongAt0", _, false),
        ("jdk/internal/reflect/ConstantPool", "getDoubleAt0", _, false):
        return "spacebound_constant_pool_unsupported_long"
    case ("jdk/internal/reflect/ConstantPool", "getClassAt0", _, false),
        ("jdk/internal/reflect/ConstantPool", "getClassAtIfLoaded0", _, false),
        ("jdk/internal/reflect/ConstantPool", "getMethodAt0", _, false),
        ("jdk/internal/reflect/ConstantPool", "getMethodAtIfLoaded0", _, false),
        ("jdk/internal/reflect/ConstantPool", "getFieldAt0", _, false),
        ("jdk/internal/reflect/ConstantPool", "getFieldAtIfLoaded0", _, false),
        ("jdk/internal/reflect/ConstantPool", "getMemberRefInfoAt0", _, false),
        ("jdk/internal/reflect/ConstantPool", "getNameAndTypeRefInfoAt0", _, false),
        ("jdk/internal/reflect/ConstantPool", "getStringAt0", _, false),
        ("jdk/internal/reflect/ConstantPool", "getUTF8At0", _, false):
        return "spacebound_constant_pool_unsupported_ptr"
    case ("jdk/internal/misc/VM", "isSystemDomainLoader", "(Ljava/lang/ClassLoader;)Z", true):
        return "spacebound_is_system_loader"
    case ("java/lang/ClassLoader", "loadLibrary", _, true):
        return "spacebound_classloader_load_library"
    case ("java/lang/ClassLoader", "findNative", _, true):
        return "spacebound_classloader_find_native"

    case ("apple/security/KeychainStore", "_getEncodedKeyData", _, false):
        return "spacebound_keychain_encoded_key"
    case ("apple/security/KeychainStore", "_addItemToKeychain", _, false):
        return "spacebound_keychain_add_item"
    case ("apple/security/KeychainStore", "_removeItemFromKeychain", _, false):
        return "spacebound_keychain_remove_item"
    case ("apple/security/KeychainStore", "_releaseKeychainItemRef", _, false):
        return "spacebound_keychain_release_item"
    case ("apple/security/KeychainStore", "_scanKeychain", _, false):
        return "spacebound_keychain_scan"
    case ("java/lang/ProcessEnvironment", "environ", _, true):
        return "spacebound_process_environment"
    case ("java/lang/ProcessHandleImpl", "getProcessPids0", _, true):
        return "spacebound_process_list"
    case ("java/lang/ProcessHandleImpl", "waitForProcessExit0", _, true):
        return "spacebound_process_wait"
    case ("java/lang/ProcessImpl", "init", _, true):
        return "spacebound_process_init"
    case ("java/lang/ProcessImpl", "forkAndExec", _, false):
        return "spacebound_process_start_program"
    case ("java/lang/Shutdown", "beforeHalt", _, true):
        return "spacebound_shutdown_before_halt"
    case ("java/lang/Shutdown", "halt0", _, true):
        return "spacebound_shutdown_halt"
    case ("java/lang/Throwable", "fillInStackTrace", "(I)Ljava/lang/Throwable;", false):
        return "spacebound_throwable_fill_depth"
    case ("jdk/internal/misc/PreviewFeatures", "isPreviewEnabled", _, true):
        return "spacebound_preview_feature"
    case ("jdk/internal/misc/VM", "getuid", _, true): return "spacebound_vm_uid"
    case ("jdk/internal/misc/VM", "geteuid", _, true): return "spacebound_vm_euid"
    case ("jdk/internal/misc/VM", "getgid", _, true): return "spacebound_vm_gid"
    case ("jdk/internal/misc/VM", "getegid", _, true): return "spacebound_vm_egid"
    case ("jdk/internal/misc/VM", "latestUserDefinedLoader0", _, true):
        return "spacebound_vm_latest_loader"
    case ("jdk/internal/misc/VM", "getRuntimeArguments", _, true):
        return "spacebound_vm_arguments"
    case ("jdk/internal/misc/ScopedMemoryAccess", "closeScope0", _, false):
        return "spacebound_scoped_close_scope"
    case ("java/lang/StackTraceElement", "initStackTraceElements", _, true):
        return "spacebound_stack_trace_init_elements"
    case ("java/lang/StackTraceElement", "initStackTraceElement", _, true):
        return "spacebound_stack_trace_init_element"
    case ("java/lang/StackStreamFactory", "checkStackWalkModes", _, true):
        return "spacebound_stack_check_modes"
    case ("java/lang/StackStreamFactory$AbstractStackWalker", "callStackWalk", _, false):
        return "spacebound_stack_call_walk"
    case ("java/lang/StackStreamFactory$AbstractStackWalker", "fetchStackFrames", _, false):
        return "spacebound_stack_fetch_frames"
    case ("java/lang/StackStreamFactory$AbstractStackWalker", "setContinuation", _, false):
        return "spacebound_stack_set_continuation"
    case ("sun/net/spi/DefaultProxySelector", "getSystemProxies", _, false):
        return "spacebound_proxy_system"
    case ("java/util/ServiceLoader$LayerLookupIterator", "providers", _, false):
        return "spacebound_layer_iterator_providers"
    case ("java/lang/ref/Reference", "getAndClearReferencePendingList", _, true):
        return "spacebound_reference_get_and_clear"
    case ("java/lang/ref/Reference", "hasReferencePendingList", _, true):
        return "spacebound_reference_has_pending"
    case ("java/lang/ref/Reference", "waitForReferencePendingList", _, true):
        return "spacebound_reference_wait_pending"
    case ("sun/net/www/ParseUtil", "decode", "(Ljava/lang/String;)Ljava/lang/String;", true):
        return "spacebound_url_decode"
    // See `emitURLHandler`.
    case ("java/nio/charset/Charset", "lookupViaProviders", _, true): return "spacebound_other_charset"
    case ("java/net/URL", "lookupViaProviders", "(Ljava/lang/String;)Ljava/net/URLStreamHandler;", true):
        return "spacebound_url_protocol"
    case ("sun/security/action/GetPropertyAction", "privilegedGetProperty",
        "(Ljava/lang/String;)Ljava/lang/String;", true):
        return "spacebound_system_property"
    case ("sun/security/action/GetPropertyAction", "privilegedGetProperty",
        "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;", true):
        return "spacebound_system_property_or"
    case ("java/lang/Integer", "getInteger", "(Ljava/lang/String;)Ljava/lang/Integer;", true):
        return "spacebound_integer_property"
    case ("java/lang/Integer", "getInteger", "(Ljava/lang/String;I)Ljava/lang/Integer;", true):
        return "spacebound_integer_property_or"
    case ("java/lang/Integer", "parseInt", "(Ljava/lang/CharSequence;III)I", true):
        return "spacebound_integer_parse_range"
    case ("java/util/Formatter", "getZero", "(Ljava/util/Locale;)C", true):
        return "spacebound_locale_zero_digit"
    case ("java/util/Formatter", "getDecimalSeparator", "(Ljava/util/Locale;)C", true):
        return "spacebound_locale_decimal_separator"
    case ("java/util/Formatter", "getGroupingSeparator", "(Ljava/util/Locale;)C", true):
        return "spacebound_locale_grouping_separator"
    default:
        if owner == "sun/util/locale/provider/HostLocaleProviderAdapterImpl",
            let function = hostLocaleFunction(name: name, descriptor: descriptor)
        {
            return function
        }
        if let function = textFunction(owner: owner, name: name, descriptor: descriptor, isStatic: isStatic) {
            return function
        }
        if let function = fileSystemFunction(owner: owner, name: name, descriptor: descriptor)
            ?? timeFunction(owner: owner, name: name)
            ?? (isCurrencySymbol(owner: owner, name: name, descriptor: descriptor) ? "spacebound_currency_symbol" : nil)
            ?? systemFunction(owner: owner, name: name, descriptor: descriptor)
            ?? loaderFunction(owner: owner, name: name, descriptor: descriptor)
            ?? moduleFunction(owner: owner, name: name)
            ?? (isNetworkFunction(owner: owner, name: name, descriptor: descriptor)
                ? networkFunction(owner: owner, name: name) : nil)
        { return function }
        guard !isStatic else {
            return byteArrayFunction(owner: owner, name: name) ?? threadStaticFunction(owner: owner, name: name)
                ?? zipFunction(owner: owner, name: name, descriptor: descriptor)
                ?? streamFunction(owner: owner, name: name, descriptor: descriptor)
        }
        if owner == threadOwner, let function = threadFunction(name: name, descriptor: descriptor) { return function }
        return reflectionFunction(owner: owner, name: name, descriptor: descriptor)
            ?? atomicFunction(owner: owner, name: name, descriptor: descriptor)
            ?? streamFunction(owner: owner, name: name, descriptor: descriptor)
            ?? zipFunction(owner: owner, name: name, descriptor: descriptor)
            ?? threadPoolFunction(owner: owner, name: name, descriptor: descriptor)
    }
}

/// `Properties.store` writes `new Date()` as a comment. The text of that date
/// stands in for the object. Some builds of the JDK call their own
/// `getFormattedTimestamp` instead, which is a hook.
func isPropertiesDate(caller: String, name: String) -> Bool {
    caller == "java/util/Properties" && name == "java/util/Date"
}

/// Registers the JDK's own way into package-private parts of a class whose
/// methods are hooks or have no use here.
func isAccessRegistration(owner: String, name: String) -> Bool {
    owner == "jdk/internal/access/SharedSecrets"
        && ["setJavaIOFileDescriptorAccess", "setJavaIOCPrintWriterAccess",
            "setJavaIOCPrintStreamAccess", "setJavaIOPrintStreamAccess"].contains(name)
}

/// Static questions with one answer in a native image.
func fixedAnswer(owner: String, name: String) -> Int? {
    switch (owner, name) {
    // There is never a security manager, and the image starts booted.
    case ("java/lang/System", "getSecurityManager"): return 0
    case ("java/security/AccessController", "getContext"),
        // Null says that every caller may do everything.
        ("java/security/AccessController", "getStackAccessControlContext"),
        ("java/security/AccessController", "getInheritedAccessControlContext"): return 0
    case ("jdk/internal/misc/VM", "isBooted"): return 1
    // `SYSTEM_BOOTED`.
    case ("jdk/internal/misc/VM", "initLevel"): return 4
    // Readers and writers then lock on an object's monitor.
    case ("jdk/internal/misc/InternalLock", "newLockOrNull"): return 0
    case ("java/lang/ThreadLocal", "traceVirtualThreadLocals"): return 0
    case ("java/util/spi/LocaleServiceProvider", "checkPermission"): return 0
    // Every target has atomic instructions for eight bytes.
    case ("java/util/concurrent/atomic/AtomicLong", "VMSupportsCS8"): return 1
    // See `threadPoolFunction`.
    case (threadContainer, "create"): return 0
    // Windows only.
    case ("java/io/FileDescriptor", "getHandle"): return -1
    case ("java/io/FileDescriptor", "getAppend"): return 0
    // Its methods are hooks; see `ignoresReceiver`.
    case ("jdk/internal/access/SharedSecrets", "getJavaIOFileDescriptorAccess"),
        ("jdk/internal/access/SharedSecrets", "getJavaUtilCollectionAccess"),
        ("jdk/internal/access/SharedSecrets", "getJavaIOPrintStreamAccess"),
        ("jdk/internal/access/SharedSecrets", "getJavaIOPrintWriterAccess"),
        ("jdk/internal/access/SharedSecrets", "getJavaObjectInputStreamAccess"): return 0
    case ("jdk/internal/util/random/RandomSupport", "secureRandomSeedRequested"): return 0
    // The property that fixes the date in a stored `Properties` file.
    case ("jdk/internal/util/StaticProperty", "javaPropertiesDate"): return 0
    case ("java/lang/ref/Finalizer", "isFinalizationEnabled"): return 0
    // Only tells the scheduler of virtual threads.
    case ("jdk/internal/misc/Blocker", "begin"): return 0
    // `spacebound_other_charset` looks in both places.
    case ("java/nio/charset/Charset", "lookupExtendedCharset"),
        ("java/nio/charset/spi/CharsetProvider", "checkPermission"): return 0
    // Loads handler classes by name, from packages a property lists.
    case ("java/net/URL", "lookupViaProperty"): return 0
    default: return fileSystemAnswer(owner: owner, name: name) ?? loaderAnswer(owner: owner, name: name)
            ?? networkAnswer(owner: owner, name: name)
    }
}

/// Parts of the JDK's URL code that open connections or look up hosts, and
/// of its formatter that print dates and big numbers. They compile, so that
/// the rest of the class can run, and abort if reached.
func isUnimplementedCall(caller: String, owner: String, name: String, descriptor: String) -> Bool {
    switch (owner, name) {
    case ("java/util/Tripwire", "trip"): return true
    case _ where isUnimplementedTimeCall(owner: owner, name: name): return true
    case _ where isModuleProviderCall(caller: caller, owner: owner, name: name): return true
    case _ where isWorkerWithPermissions(owner: owner, name: name): return true
    case _ where isNameOnlyClass(owner) && !isReplacedMethod(owner: owner, name: name):
        return !isIgnoredObject(caller: caller, name: owner)
            && loaderFunction(owner: owner, name: name, descriptor: descriptor) == nil
    case (classLoader, _): return isUnimplementedLoaderCall(caller: caller, owner: owner, name: name)
    case _ where isUnimplementedFileSystemCall(owner: owner, name: name): return true
    case _ where isUnimplementedNetworkCall(owner: owner, name: name): return true
    case (formatterOwner, _), (formatSpecifierOwner, _):
        return isUnimplementedFormat(name: name, descriptor: descriptor)
    default:
        return isUnimplementedClass(caller: caller, name: owner)
    }
}

/// Whether code of `caller` that uses a class, or this method of it, ends the
/// program there. The search for reachable code does not go on after that.
public func endsProgram(caller: String, owner: String, member: (name: String, descriptor: String)?) -> Bool {
    guard let member else { return isUnimplementedClass(caller: caller, name: owner) }
    return callerFunction(caller: caller, owner: owner, name: member.name, descriptor: member.descriptor) == nil
        && isUnimplementedCall(caller: caller, owner: owner, name: member.name, descriptor: member.descriptor)
}

/// Whether the runtime has the method, though the class has Java code for it.
public func hasRuntimeBody(_ method: MethodRef) -> Bool {
    isThrowableBody(owner: method.className, name: method.name, descriptor: method.descriptor)
}

/// Whether code of `caller` that uses the class `name` ends the program there.
public func isUnimplementedClass(caller: String, name: String) -> Bool {
    // Seeds from the system, for a property that `fixedAnswer` says is not set.
    if caller == "jdk/internal/util/random/RandomSupport", name == "java/security/SecureRandom" { return true }
    if isUnimplementedFileSystemClass(caller: caller, name: name)
        || isUnimplementedTimeClass(caller: caller, name: name)
        || isUnimplementedLoaderClass(caller: caller, name: name)
        || isUnimplementedServiceClass(caller: caller, name: name)
        || isUnimplementedPoolClass(caller: caller, name: name)
        || isUnimplementedNumberFormatClass(caller: caller, name: name)
        || isUnimplementedNetworkClass(caller: caller, name: name)
    { return true }
    if caller.hasPrefix("org/aspectj/") { return isAspectJWeavingClass(name) }
    if caller.hasPrefix("java/io/") {
        // There is no security manager to ask, and `System.out` cannot be
        // wrapped.
        return name == "java/lang/SecurityManager"
            || ["java/io/OutputStreamWriter", "java/io/PrintWriter"].contains(caller) && name == "java/io/PrintStream"
    }
    if caller.hasPrefix("java/nio/") || caller.hasPrefix("sun/nio/cs/") {
        return name.hasPrefix("jdk/internal/foreign/")
    }
    if caller == formatSpecifierOwner {
        return name.hasPrefix("java/text/") && name != "java/text/DateFormatSymbols"
            || name.hasPrefix("sun/util/locale/provider/")
    }
    // The files of a JDK's own modules.
    return caller.hasPrefix("java/net/URL") && name == "sun/net/www/protocol/jrt/Handler"
}

/// The text of a `File` separator constant on macOS and Linux.
func fileSeparator(owner: String, field: String) -> String? {
    guard owner == "java/io/File" else { return nil }
    switch field {
    case "separator", "separatorChar": return "/"
    case "pathSeparator", "pathSeparatorChar": return ":"
    default: return nil
    }
}

func isPlatformHook(owner: String, name: String, descriptor: String, isStatic: Bool) -> Bool {
    runtimeFunction(owner: owner, name: name, descriptor: descriptor, isStatic: isStatic) != nil
        || isStatic && isAccessRegistration(owner: owner, name: name)
        || isStatic && isStreamNoOp(owner: owner, name: name)
        || isStatic && fixedAnswer(owner: owner, name: name) != nil
        || isUnimplementedCall(caller: "", owner: owner, name: name, descriptor: descriptor)
}

/// The formatter asks whether a locale is `Locale.US` before it looks up the
/// size of a digit group. Every locale the runtime has numbers for groups by
/// three digits, as `Locale.US` does.
func isGroupSizeQuestion(caller: String, owner: String, name: String) -> Bool {
    caller == formatSpecifierOwner && owner == "java/util/Locale" && name == "equals"
}

extension MethodEmitter {
    /// See `isPlatformHook`.
    mutating func emitPlatformHook(
        owner: String, name: String, descriptor: String, parsed: ParsedMethodDescriptor, isStatic: Bool,
        depth: inout Int, offset: Int
    ) throws {
        if isAccessRegistration(owner: owner, name: name) {
            _ = try popSlot(depth: &depth)
            return
        }
        if context.hasHostResolverProvider, owner == "java/net/InetAddress", name == "resolver",
            descriptor == "()Ljava/net/spi/InetAddressResolver;", isStatic
        {
            let symbol = mangleMethod(className: owner, name: name, descriptor: descriptor)
            declares.insert(
                llvmDeclare(mangled: symbol, returns: parsed.returns, params: parsed.parameters, isStatic: true))
            let result = fresh("%hr")
            emit("  \(result) = call ptr @\(symbol)()")
            pushPtr(result, depth: &depth)
            emitPendingCheck(at: offset)
            return
        }
        if isStatic, isStreamNoOp(owner: owner, name: name) {
            for _ in parsed.parameters { _ = try popSlot(depth: &depth) }
            return
        }
        let replacement = callerFunction(
            caller: classFile.thisClass, owner: owner, name: name, descriptor: descriptor)
        if isStatic, replacement == nil, let answer = fixedAnswer(owner: owner, name: name) {
            for _ in parsed.parameters { _ = try popSlot(depth: &depth) }
            emit("  store i64 \(answer), ptr \(slot(depth))")
            depth += 1
            return
        }
        if isGroupSizeQuestion(caller: classFile.thisClass, owner: owner, name: name) {
            _ = try popRefSlot(depth: &depth)
            _ = try popReceiverNonNull(depth: &depth, offset: offset)
            pushIntValue("1", depth: &depth)
            return
        }
        if replacement == nil,
            isUnimplementedCall(caller: classFile.thisClass, owner: owner, name: name, descriptor: descriptor)
                || isAbsentPool(owner)
        {
            for _ in parsed.parameters { _ = try popSlot(depth: &depth) }
            if !isStatic { _ = try popSlot(depth: &depth) }
            emitUnimplementedJDKTrap("\(owner).\(name)", depth: &depth, offset: offset)
            if parsed.returns == nil { depth -= 1 }
            return
        }
        guard
            let function = replacement
                ?? context.memo.runtimeHookFunction(
                    owner: owner, name: name, descriptor: descriptor, isStatic: isStatic)
        else { throw fail("internal error: no runtime function for \(owner).\(name)", at: offset) }
        var arguments: [String] = []
        var attributes: String?
        for parameter in parsed.parameters.reversed() {
            switch parameter {
            case .int, .float: arguments.insert("i32 \(try popIntSlot(depth: &depth))", at: 0)
            case .long, .double: arguments.insert("i64 \(try popLongSlot(depth: &depth))", at: 0)
            default:
                let value = try popRefSlot(depth: &depth)
                if fillsFileAttributes(owner: owner, descriptor: descriptor) { attributes = value }
                if let argument = try fileSystemArgument(
                    value, type: parameter, owner: owner, name: name, offset: offset)
                {
                    arguments.insert("ptr \(argument)", at: 0)
                }
            }
        }
        if let property = staticProperty(owner: owner, name: name) {
            let (label, length) = stringConstant(property, prefix: ".prop")
            arguments.append("ptr \(constPtr(label, length))")
        }
        if !isStatic {
            let receiver = replacement != nil || ignoresReceiver(owner: owner)
                ? try popRefSlot(depth: &depth) : try popReceiverNonNull(depth: &depth, offset: offset)
            let argument: String
            if passesInflaterCounts(owner: owner, name: name) {
                let made = try fieldAddress("outputConsumed:I", of: owner, in: receiver, offset: offset)
                arguments.insert("ptr \(made)", at: 0)
                argument = try fieldAddress("inputConsumed:I", of: owner, in: receiver, offset: offset)
            } else if passesDescriptor(owner: owner) {
                argument = try descriptorAddress(receiver: receiver, owner: owner, offset: offset)
            } else if owner == fileKey {
                argument = try fieldAddress("st_dev:J", of: fileKey, in: receiver, offset: offset)
            } else if isCurrencySymbol(owner: owner, name: name, descriptor: descriptor) {
                let field = try fieldAddress(
                    "currencyCode:Ljava/lang/String;", of: owner, in: receiver, offset: offset)
                argument = fresh("%cc")
                emit("  \(argument) = load ptr, ptr \(field)")
            } else {
                argument = receiver
            }
            arguments.insert("ptr \(argument)", at: 0)
        }
        let returns = llvmReturn(parsed.returns)
        if !isDeclaredInEveryModule(function) {
            declares.insert(
                "declare \(returns) @\(function)(\(arguments.map { $0.prefix { $0 != " " } }.joined(separator: ", ")))")
        }
        let call = "call \(returns) @\(function)(\(arguments.joined(separator: ", ")))"
        guard let returnType = parsed.returns else {
            emit("  \(call)")
            if throwsUnixException(owner: owner, name: name, descriptor: descriptor) { try emitUnixExceptionCheck(offset: offset) }
            if let attributes { try emitFileAttributes(into: attributes, offset: offset) }
            emitPendingCheck(at: offset)
            return
        }
        let result = fresh("%hk")
        emit("  \(result) = \(call)")
        if throwsUnixException(owner: owner, name: name, descriptor: descriptor) { try emitUnixExceptionCheck(offset: offset) }
        if let attributes { try emitFileAttributes(into: attributes, offset: offset) }
        switch returnType {
        case .int, .float: pushIntValue(result, depth: &depth)
        case .long, .double:
            emit("  store i64 \(result), ptr \(slot(depth))")
            depth += 1
        default: pushPtr(result, depth: &depth)
        }
        emitPendingCheck(at: offset)
    }
}

/// Serialization hooks declared by a class or its superclasses, as a bitmask
/// that the runtime reads through `ObjectOutputStream.serializationHooks`.
func serializationHookFlags(of classFile: ClassFile, in hierarchy: ClassHierarchy) -> Int {
    func conformsTo(_ name: String, _ target: String, seen: inout Set<String>) -> Bool {
        guard seen.insert(name).inserted else { return false }
        if name == target { return true }
        guard let file = hierarchy.classes[name] else { return false }
        if file.interfaces.contains(where: { conformsTo($0, target, seen: &seen) }) { return true }
        if let superName = file.superClass, conformsTo(superName, target, seen: &seen) { return true }
        return false
    }
    var seen = Set<String>()
    guard conformsTo(classFile.thisClass, "java/io/Serializable", seen: &seen) else { return 0 }
    var flags = 0
    let methods = classFile.methods
    if methods.contains(where: {
        $0.name == "writeObject" && $0.descriptor == "(Ljava/io/ObjectOutputStream;)V"
            && $0.accessFlags & 0x0008 == 0 && $0.code != nil
    }) { flags |= 1 }
    if methods.contains(where: {
        $0.name == "readObject" && $0.descriptor == "(Ljava/io/ObjectInputStream;)V"
            && $0.accessFlags & 0x0008 == 0 && $0.code != nil
    }) { flags |= 2 }
    if methods.contains(where: {
        $0.name == "readObjectNoData" && $0.descriptor == "()V" && $0.accessFlags & 0x0008 == 0
            && $0.code != nil
    }) { flags |= 4 }
    if methods.contains(where: {
        $0.name == "writeReplace" && $0.descriptor == "()Ljava/lang/Object;"
            && $0.accessFlags & 0x0008 == 0 && $0.code != nil
    }) { flags |= 8 }
    if methods.contains(where: {
        $0.name == "readResolve" && $0.descriptor == "()Ljava/lang/Object;"
            && $0.accessFlags & 0x0008 == 0 && $0.code != nil
    }) { flags |= 16 }
    if classFile.fields.contains(where: { $0.name == "serialPersistentFields" }) { flags |= 32 }
    var externalizableSeen = Set<String>()
    if conformsTo(classFile.thisClass, "java/io/Externalizable", seen: &externalizableSeen) { flags |= 64 }
    if classFile.superClass == "java/lang/Record" { flags |= 128 }
    // Bit 8 is internal to ObjectStreamClass's default serialVersionUID
    // computation: the class has a static initializer, which the JDK includes
    // as a synthetic `<clinit>` method in the digest.
    if methods.contains(where: { $0.name == "<clinit>" }) { flags |= 256 }
    return flags
}
