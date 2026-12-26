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
    case ("java/net/URI", "encode", "(Ljava/lang/String;)Ljava/lang/String;", true):
        return "spacebound_uri_encode"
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
    // It never maps the file; see `isUnimplementedFileSystemCall`.
    case (linesSpliterator, "unmap", "()V", _): return "spacebound_lines_unmap"
    case ("java/lang/ExceptionInInitializerError", "getException", "()Ljava/lang/Throwable;", false):
        return "spacebound_initializer_error_cause"
    case ("java/lang/Object", "clone", "()Ljava/lang/Object;", false): return "spacebound_object_clone"
    case ("org/springframework/objenesis/SpringObjenesis", "newInstance", "(Ljava/lang/Class;Z)Ljava/lang/Object;", false):
        return "spacebound_instance_without_constructor"
    case ("jdk/internal/util/ArraysSupport", "mismatch", "([B[BI)I", true): return "spacebound_bytes_mismatch"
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
    case ("java/lang/reflect/Proxy", "getInvocationHandler", _, true):
        return "spacebound_proxy_invocation_handler"
    case ("java/lang/Float", "valueOf", "(Ljava/lang/String;)Ljava/lang/Float;", true):
        return "spacebound_float_valueof_string"
    case ("java/lang/Double", "valueOf", "(Ljava/lang/String;)Ljava/lang/Double;", true):
        return "spacebound_double_valueof_string"
    case ("jdk/internal/misc/VM", "isSystemDomainLoader", "(Ljava/lang/ClassLoader;)Z", true):
        return "spacebound_is_system_loader"
    case ("sun/net/www/ParseUtil", "decode", "(Ljava/lang/String;)Ljava/lang/String;", true):
        return "spacebound_url_decode"
    // See `emitURLHandler`.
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
        if let function = textFunction(owner: owner, name: name, descriptor: descriptor, isStatic: isStatic) {
            return function
        }
        if let function = fileSystemFunction(owner: owner, name: name, descriptor: descriptor)
            ?? timeFunction(owner: owner, name: name)
            ?? (isCurrencySymbol(owner: owner, name: name, descriptor: descriptor) ? "spacebound_currency_symbol" : nil)
            ?? systemFunction(owner: owner, name: name, descriptor: descriptor)
            ?? loaderFunction(owner: owner, name: name, descriptor: descriptor)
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

/// Registers the JDK's own way into package-private parts of `URI` and
/// `URL`, which nothing outside the JDK can ask for.
func isAccessRegistration(owner: String, name: String) -> Bool {
    owner == "jdk/internal/access/SharedSecrets"
        && ["setJavaNetUriAccess", "setJavaNetURLAccess", "setJavaNioAccess",
            "setJavaIOFileDescriptorAccess", "setJavaIOCPrintWriterAccess", "setJavaUtilConcurrentFJPAccess",
            "setJavaNetInetAddressAccess", "setJavaNetHttpCookieAccess", "setJavaSecuritySpecAccess",
            "setJavaIOCPrintStreamAccess", "setJavaIOPrintStreamAccess",
            "setJavaUtilResourceBundleAccess"]
            .contains(name)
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
    // Memory outside the heap has no limit of its own.
    case ("jdk/internal/misc/VM", "maxDirectMemory"): return .max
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
        ("jdk/internal/access/SharedSecrets", "getJavaUtilCollectionAccess"): return 0
    case ("jdk/internal/util/random/RandomSupport", "secureRandomSeedRequested"): return 0
    // The property that fixes the date in a stored `Properties` file.
    case ("jdk/internal/util/StaticProperty", "javaPropertiesDate"): return 0
    // Only tells the scheduler of virtual threads.
    case ("jdk/internal/misc/Blocker", "begin"): return 0
    // No providers of further charsets.
    case ("java/nio/charset/Charset", "lookupViaProviders"),
        ("java/nio/charset/Charset", "lookupExtendedCharset"),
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
    case ("java/net/URL", "checkSpecifyHandler"): return true
    case ("java/util/Tripwire", "trip"): return true
    case ("java/lang/reflect/Executable", "toGenericString"): return true
    case (_, "getAnnotatedParameterTypes") where owner.hasPrefix("java/lang/reflect/"): return true
    // Every proxy has the same class.
    case ("java/lang/reflect/Proxy", "getProxyClass"): return true
    case _ where isUnimplementedTimeCall(owner: owner, name: name): return true
    case _ where isModuleProviderCall(owner: owner, name: name): return true
    case _ where isWorkerWithPermissions(owner: owner, name: name): return true
    case ("java/lang/invoke/MethodHandles$Lookup", "defineClass"): return true
    case _ where isNameOnlyClass(owner):
        return !isIgnoredObject(caller: caller, name: owner)
            && loaderFunction(owner: owner, name: name, descriptor: descriptor) == nil
    case (classLoader, _): return isUnimplementedLoaderCall(caller: caller, owner: owner, name: name)
    // Annotations of type variables and their bounds.
    case ("sun/reflect/annotation/TypeAnnotationParser", _), ("sun/reflect/annotation/AnnotationSupport", _),
        ("sun/reflect/annotation/AnnotationType", _): return true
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
    // Buffers that need cleanup when a thread ends.
    if caller == "java/lang/ThreadLocal", name == "jdk/internal/misc/TerminatingThreadLocal" { return true }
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
    guard caller.hasPrefix("java/net/URL") || caller.hasPrefix("sun/net/www/protocol/") else { return false }
    return [
        "java/text/Collator",
        "sun/net/www/protocol/jar/JarURLConnection", "sun/net/www/protocol/jrt/Handler",
    ].contains(name)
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
        syncLine(at: offset)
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
                ?? runtimeFunction(owner: owner, name: name, descriptor: descriptor, isStatic: isStatic)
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
            if throwsUnixException(owner: owner, name: name) { try emitUnixExceptionCheck(offset: offset) }
            if let attributes { try emitFileAttributes(into: attributes, offset: offset) }
            emitPendingCheck(at: offset)
            return
        }
        let result = fresh("%hk")
        emit("  \(result) = \(call)")
        if throwsUnixException(owner: owner, name: name) { try emitUnixExceptionCheck(offset: offset) }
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
