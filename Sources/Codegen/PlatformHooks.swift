import Analysis
import ClassFile

/// JDK methods that are one call to a runtime function with the same
/// arguments: `java.io.File`, native stream methods, reflection and atomic objects, which the
/// runtime implements, the parts of `java.net.URI` that go through charset
/// encoders, and the parts of `java.util.Formatter` that go through locale data.
func runtimeFunction(owner: String, name: String, descriptor: String, isStatic: Bool) -> String? {
    switch (owner, name, descriptor, isStatic) {
    case ("java/io/File", "<init>", "(Ljava/lang/String;Ljava/lang/String;)V", false):
        return "spacebound_file_init_child"
    case ("java/io/File", "<init>", "(Ljava/io/File;Ljava/lang/String;)V", false):
        return "spacebound_file_init_in"
    case ("java/io/File", "exists", "()Z", false): return "spacebound_file_exists"
    case ("java/io/File", "isDirectory", "()Z", false): return "spacebound_file_is_directory"
    case ("java/io/File", "isFile", "()Z", false): return "spacebound_file_is_regular"
    case ("java/io/File", "isAbsolute", "()Z", false): return "spacebound_file_is_absolute"
    case ("java/io/File", "canRead", "()Z", false): return "spacebound_file_can_read"
    case ("java/io/File", "canWrite", "()Z", false): return "spacebound_file_can_write"
    case ("java/io/File", "length", "()J", false): return "spacebound_file_length"
    case ("java/io/File", "lastModified", "()J", false): return "spacebound_file_last_modified"
    case ("java/io/File", "mkdir", "()Z", false): return "spacebound_file_mkdir"
    case ("java/io/File", "mkdirs", "()Z", false): return "spacebound_file_mkdirs"
    case ("java/io/File", "getParentFile", "()Ljava/io/File;", false): return "spacebound_file_parent_file"
    case ("java/io/File", "getAbsoluteFile", "()Ljava/io/File;", false): return "spacebound_file_absolute_file"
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
    // UTF-8 unless a property says otherwise, since JDK 18.
    case ("jdk/internal/util/StaticProperty", "fileEncoding", "()Ljava/lang/String;", true):
        return "spacebound_file_encoding"
    case ("java/util/Properties", "getFormattedTimestamp", "()Ljava/lang/String;", true):
        return "spacebound_formatted_timestamp"
    case ("java/lang/Byte", "compare", "(BB)I", true): return "spacebound_byte_compare"
    case ("java/lang/Double", "toHexString", "(D)Ljava/lang/String;", true):
        return "spacebound_double_to_hex"
    case ("java/lang/reflect/Proxy", "isProxyClass", "(Ljava/lang/Class;)Z", true):
        return "spacebound_proxy_is_class"
    case ("jdk/internal/misc/VM", "isSystemDomainLoader", "(Ljava/lang/ClassLoader;)Z", true):
        return "spacebound_is_system_loader"
    case ("sun/net/www/ParseUtil", "decode", "(Ljava/lang/String;)Ljava/lang/String;", true):
        return "spacebound_url_decode"
    case ("java/net/URL", "lookupViaProviders", "(Ljava/lang/String;)Ljava/net/URLStreamHandler;", true):
        return "spacebound_url_handler_provider"
    case ("sun/security/action/GetPropertyAction", "privilegedGetProperty",
        "(Ljava/lang/String;)Ljava/lang/String;", true):
        return "spacebound_system_property"
    case ("sun/security/action/GetPropertyAction", "privilegedGetProperty",
        "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;", true):
        return "spacebound_system_property_or"
    case ("java/lang/Integer", "parseInt", "(Ljava/lang/CharSequence;III)I", true):
        return "spacebound_integer_parse_range"
    case ("java/util/Locale", "equals", "(Ljava/lang/Object;)Z", false): return "spacebound_locale_equals"
    case ("java/util/regex/Matcher", "find", "(I)Z", false): return "spacebound_matcher_find_from"
    case ("java/util/regex/Matcher", "start", "(I)I", false): return "spacebound_matcher_group_start"
    case ("java/util/regex/Matcher", "end", "(I)I", false): return "spacebound_matcher_group_end"
    case ("java/util/regex/Matcher", "group", "(I)Ljava/lang/String;", false):
        return "spacebound_matcher_group_text"
    case ("java/util/Formatter", "getZero", "(Ljava/util/Locale;)C", true):
        return "spacebound_locale_zero_digit"
    case ("java/util/Formatter", "getDecimalSeparator", "(Ljava/util/Locale;)C", true):
        return "spacebound_locale_decimal_separator"
    case ("java/util/Formatter", "getGroupingSeparator", "(Ljava/util/Locale;)C", true):
        return "spacebound_locale_grouping_separator"
    default:
        guard !isStatic else { return byteArrayFunction(owner: owner, name: name) }
        return reflectionFunction(owner: owner, name: name, descriptor: descriptor)
            ?? atomicFunction(owner: owner, name: name, descriptor: descriptor)
            ?? streamFunction(owner: owner, name: name, descriptor: descriptor)
    }
}

/// `File.toURI` finds the path in the runtime and compiles to
/// `URI.create` on the result.
let fileToURI = (owner: "java/io/File", name: "toURI", descriptor: "()Ljava/net/URI;")

func isFileToURI(owner: String, name: String, descriptor: String) -> Bool {
    (owner, name, descriptor) == fileToURI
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
            "setJavaIOFileDescriptorAccess", "setJavaIOCPrintWriterAccess"]
            .contains(name)
}

/// Static questions with one answer in a native image.
func fixedAnswer(owner: String, name: String) -> Int? {
    switch (owner, name) {
    // There is never a security manager, and the image starts booted.
    case ("java/lang/System", "getSecurityManager"): return 0
    case ("jdk/internal/misc/VM", "isBooted"): return 1
    // Readers and writers then lock on an object's monitor.
    case ("jdk/internal/misc/InternalLock", "newLockOrNull"): return 0
    case ("java/lang/ThreadLocal", "traceVirtualThreadLocals"): return 0
    // Windows only.
    case ("java/io/FileDescriptor", "getHandle"): return -1
    case ("java/io/FileDescriptor", "getAppend"): return 0
    // Its methods are hooks; see `ignoresReceiver`.
    case ("jdk/internal/access/SharedSecrets", "getJavaIOFileDescriptorAccess"): return 0
    // The property that fixes the date in a stored `Properties` file.
    case ("jdk/internal/util/StaticProperty", "javaPropertiesDate"): return 0
    // Only tells the scheduler of virtual threads.
    case ("jdk/internal/misc/Blocker", "begin"): return 0
    // No providers of further charsets.
    case ("java/nio/charset/Charset", "lookupViaProviders"),
        ("java/nio/charset/Charset", "lookupExtendedCharset"),
        ("java/nio/charset/spi/CharsetProvider", "checkPermission"): return 0
    // Array memory needs no access checks.
    case ("jdk/internal/misc/ScopedMemoryAccess", "getScopedMemoryAccess"): return 0
    // Loads handler classes by name, from packages a property lists.
    case ("java/net/URL", "lookupViaProperty"): return 0
    default: return nil
    }
}

/// Parts of the JDK's URL code that open connections or look up hosts, and
/// of its formatter that print dates and big numbers. They compile, so that
/// the rest of the class can run, and abort if reached.
func isUnimplementedCall(caller: String, owner: String, name: String, descriptor: String) -> Bool {
    switch (owner, name) {
    case ("java/net/URL", "openStream"), ("java/net/URL", "checkSpecifyHandler"):
        return true
    case ("java/net/URL", "openConnection"):
        return descriptor != "()Ljava/net/URLConnection;"
    case ("java/lang/reflect/Executable", "toGenericString"): return true
    // Only between a char buffer and a view of a byte buffer.
    case (scopedMemoryAccess, "copySwapMemory"): return true
    case (formatterOwner, _), (formatSpecifierOwner, _):
        return isUnimplementedFormat(name: name, descriptor: descriptor)
    default:
        return isUnimplementedClass(caller: caller, name: owner)
    }
}

func isUnimplementedClass(caller: String, name: String) -> Bool {
    // Buffers that need cleanup when a thread ends.
    if caller == "java/lang/ThreadLocal", name == "jdk/internal/misc/TerminatingThreadLocal" { return true }
    if caller.hasPrefix("java/io/") {
        // There is no security manager to ask, no channel to a file, and
        // `System.out` cannot be wrapped.
        return ["java/lang/SecurityManager", "java/nio/channels/FileChannel", "sun/nio/ch/FileChannelImpl"]
            .contains(name)
            || caller == "java/io/OutputStreamWriter" && name == "java/io/PrintStream"
    }
    if caller.hasPrefix("java/nio/") || caller.hasPrefix("sun/nio/cs/") {
        // Buffers of memory outside the heap cannot be made.
        return name.hasPrefix("jdk/internal/foreign/") || name.hasPrefix("java/nio/Direct")
    }
    if caller == formatSpecifierOwner {
        return name.hasPrefix("java/text/") || name.hasPrefix("sun/util/locale/provider/")
    }
    guard caller.hasPrefix("java/net/URL") || caller.hasPrefix("sun/net/www/protocol/") else { return false }
    return [
        "java/net/InetAddress", "sun/net/www/protocol/file/FileURLConnection",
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
        || !isStatic && isFileToURI(owner: owner, name: name, descriptor: descriptor)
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
        if isStatic, let answer = fixedAnswer(owner: owner, name: name) {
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
        if isUnimplementedCall(caller: classFile.thisClass, owner: owner, name: name, descriptor: descriptor) {
            for _ in parsed.parameters { _ = try popSlot(depth: &depth) }
            if !isStatic { _ = try popSlot(depth: &depth) }
            emitUnimplementedJDKTrap("\(owner).\(name)", depth: &depth, offset: offset)
            if parsed.returns == nil { depth -= 1 }
            return
        }
        if isFileToURI(owner: owner, name: name, descriptor: descriptor) {
            let file = try popReceiverNonNull(depth: &depth, offset: offset)
            let path = fresh("%fu")
            declares.insert("declare ptr @spacebound_file_uri_text(ptr)")
            emit("  \(path) = call ptr @spacebound_file_uri_text(ptr \(file))")
            emitPendingCheck(at: offset)
            try emitGuard(for: "java/net/URI", at: offset)
            let create = mangleMethod(
                className: "java/net/URI", name: "create", descriptor: "(Ljava/lang/String;)Ljava/net/URI;")
            if classFile.thisClass != "java/net/URI" {
                let string = try parseFieldDescriptor("Ljava/lang/String;")
                declares.insert(llvmDeclare(mangled: create, returns: string, params: [string], isStatic: true))
            }
            let uri = fresh("%uri")
            emit("  \(uri) = call ptr @\(create)(ptr \(path))")
            pushPtr(uri, depth: &depth)
            emitPendingCheck(at: offset)
            return
        }
        guard
            let function = runtimeFunction(owner: owner, name: name, descriptor: descriptor, isStatic: isStatic)
        else { throw fail("internal error: no runtime function for \(owner).\(name)", at: offset) }
        var arguments: [String] = []
        for parameter in parsed.parameters.reversed() {
            switch parameter {
            case .int, .float: arguments.insert("i32 \(try popIntSlot(depth: &depth))", at: 0)
            case .long, .double: arguments.insert("i64 \(try popLongSlot(depth: &depth))", at: 0)
            default: arguments.insert("ptr \(try popRefSlot(depth: &depth))", at: 0)
            }
        }
        if !isStatic {
            let receiver = ignoresReceiver(owner: owner)
                ? try popRefSlot(depth: &depth) : try popReceiverNonNull(depth: &depth, offset: offset)
            arguments.insert(
                passesDescriptor(owner: owner)
                    ? "ptr \(try descriptorAddress(receiver: receiver, owner: owner, offset: offset))"
                    : "ptr \(receiver)",
                at: 0)
        }
        let returns = llvmReturn(parsed.returns)
        if !isDeclaredInEveryModule(function) {
            declares.insert(
                "declare \(returns) @\(function)(\(llvmArgTypes(parsed.parameters, isStatic: isStatic)))")
        }
        let call = "call \(returns) @\(function)(\(arguments.joined(separator: ", ")))"
        guard let returnType = parsed.returns else {
            emit("  \(call)")
            emitPendingCheck(at: offset)
            return
        }
        let result = fresh("%hk")
        emit("  \(result) = \(call)")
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
