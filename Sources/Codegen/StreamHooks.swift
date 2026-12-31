import Analysis
import ClassFile

/// The JDK's stream, reader, writer, buffer and charset classes compile from
/// its bytecode. These are the places where they reach the VM: native file
/// methods, `JavaLangAccess` and unchecked memory access.
func streamFunction(owner: String, name: String, descriptor: String) -> String? {
    switch (owner, name, descriptor) {
    case ("java/io/FileInputStream", "open0", _): return "spacebound_fd_open_read"
    case ("java/io/FileInputStream", "read0", _): return "spacebound_fd_read_byte"
    case ("java/io/FileInputStream", "readBytes", _): return "spacebound_fd_read"
    case ("java/io/FileInputStream", "length0", _): return "spacebound_fd_length"
    case ("java/io/FileInputStream", "position0", _): return "spacebound_fd_position"
    case ("java/io/FileInputStream", "skip0", _): return "spacebound_fd_skip"
    case ("java/io/FileInputStream", "available0", _): return "spacebound_fd_available"
    // JDK 23 on.
    case ("java/io/FileInputStream", "isRegularFile0", _): return "spacebound_fd_is_regular"
    // JDK 22 on. JDK 21 has `istty` in Java.
    case ("java/io/Console", "istty", "()Z"): return "spacebound_console_istty"
    case ("java/io/FileOutputStream", "open0", _): return "spacebound_fd_open_write"
    case ("java/io/FileOutputStream", "write", "(IZ)V"): return "spacebound_fd_write_byte"
    case ("java/io/FileOutputStream", "writeBytes", _): return "spacebound_fd_write"
    case ("java/lang/ThrowableMethods", "traceLength", _): return "spacebound_trace_length"
    case ("java/lang/ThrowableMethods", "traceText", _): return "spacebound_trace_text"
    case ("java/lang/ThrowableMethods", "traceLine", _): return "spacebound_trace_line"
    case ("java/lang/ThrowableMethods", "setTrace", _): return "spacebound_trace_set"
    case ("java/lang/ClassMethods", "permittedNames", _): return "spacebound_class_permitted"
    case ("java/lang/ClassMethods", "genericSignature", _): return "spacebound_class_generic_signature"
    case ("java/lang/ClassMethods", "rawAccessFlags", _): return "spacebound_class_access_flags_raw"
    case ("java/lang/reflect/RecordComponentMethods", "signature", _): return "spacebound_component_signature"
    case ("java/lang/reflect/MethodMethods", "callExactly", _): return "spacebound_reflect_call_exactly"
    case ("java/lang/reflect/ProxyMethods", "handlerOf", _): return "spacebound_proxy_invocation_handler"
    case ("java/lang/ClassMethods", "nestNames", _): return "spacebound_class_nest_members"
    case ("sun/reflect/annotation/TypeAnnotationParserMethods", "found", _): return "spacebound_element_type_annotations"
    case ("java/lang/ClassMethods", "hasHiddenName", _): return "spacebound_class_is_hidden"
    case ("java/util/ServiceLoaderMethods", "provider", _): return "spacebound_service_module_provider"
    case ("java/lang/ModuleLayerMethods", "module", _): return "spacebound_module_of_layer"
    case ("java/lang/ModuleLayerMethods", "emptyLayer", _): return "spacebound_module_layer_empty"
    case ("java/lang/ModuleLayerMethods", "isBoot", _): return "spacebound_module_layer_is_boot"
    case ("java/lang/ModuleMethods", "callerModule", _): return "spacebound_module_caller"
    case ("java/lang/ModuleMethods", "addReads0", _): return "spacebound_module_add_reads0"
    case ("java/lang/ModuleMethods", "addExports0", _): return "spacebound_module_add_exports0"
    case ("java/lang/ModuleMethods", "addOpens0", _): return "spacebound_module_add_opens0"
    case ("java/lang/ModuleMethods", "addExportsToAll0", _): return "spacebound_module_add_exports_to_all0"
    case ("java/lang/ModuleMethods", "addExportsToAllUnnamed0", _):
        return "spacebound_module_add_exports_to_all_unnamed0"
    case ("java/lang/ModuleMethods", "hasPackage", _): return "spacebound_module_has_package"
    case ("java/lang/ModuleMethods", "packageNames", _): return "spacebound_module_packages"
    case ("java/nio/channels/spi/AbstractInterruptibleChannelMethods", "onInterrupt", _):
        return "spacebound_thread_on_interrupt"
    case ("com/sun/crypto/provider/CounterModeMethods", "aes", _): return "spacebound_aes_ctr"
    case ("com/sun/crypto/provider/GHASH", "processBlocks", _): return "spacebound_ghash_blocks"
    case ("java/lang/Packages", "text", _): return "spacebound_package_versions"
    case ("java/lang/Packages", "member", _): return "spacebound_package_member"
    case ("java/lang/Packages", "names", _): return "spacebound_package_names"
    case ("java/lang/ProgramDomains", "executable", _): return "spacebound_program_path"
    case ("jdk/internal/misc/TerminatingThreadLocal", "atExit", _): return "spacebound_thread_at_exit"
    case ("jdk/internal/misc/InnocuousThread", "eraseThreadLocals", _): return "spacebound_thread_erase_locals"
    case ("java/lang/ref/ReferenceMethods", "nextCleared", _): return "spacebound_next_cleared_reference"
    case ("java/lang/ref/ReferenceMethods", "openPending", _): return "spacebound_open_cleared_references"
    case ("java/lang/ref/ReferenceMethods", "waitForPending", _): return "spacebound_wait_for_cleared_reference"
    case ("java/lang/ref/ReferenceMethods", "registerFinalizer0", _): return "spacebound_register_finalizer0"
    case ("java/lang/ref/ReferenceMethods", "processFinalizers", _): return "spacebound_process_finalizers"
    case ("jdk/internal/misc/VM", "maxDirectMemory", _): return "spacebound_max_direct_memory"
    case ("java/net/NetworkInterfaceMethods", "describe", _): return "spacebound_net_interfaces"
    case ("java/lang/RuntimeMethods", "addHook", _): return "spacebound_runtime_add_hook"
    case ("java/lang/RuntimeMethods", "addSystemHook", _): return "spacebound_runtime_add_system_hook"
    case ("jdk/internal/misc/Signal", "number", _): return "spacebound_signal_number"
    case ("jdk/internal/misc/Signal", "install", _): return "spacebound_signal_install"
    case ("jdk/internal/misc/Signal", "send", _): return "spacebound_signal_send"
    case ("jdk/internal/misc/Signal", "open", _): return "spacebound_signal_open"
    case ("jdk/internal/misc/Signal", "await", _): return "spacebound_signal_await"
    case ("java/lang/RuntimeMethods", "heapSize", _): return "spacebound_heap_size"
    case ("java/lang/RuntimeMethods", "heapUsed", _): return "spacebound_heap_used"
    case ("java/lang/RuntimeMethods", "maxHeap", _): return "spacebound_max_heap"
    case ("java/lang/ThreadMethods", "setMainGroup", _): return "spacebound_thread_set_main_group"
    case ("java/lang/ThreadMethods", "nextName", _): return "spacebound_thread_next_name"
    case ("java/lang/ThreadMethods", "state", _): return "spacebound_thread_state"
    case ("jdk/internal/io/JdkConsoleImpl", "echo", _): return "spacebound_console_echo"
    case ("java/lang/ContainedThreads", "atExit", _): return "spacebound_thread_set_exit_action"
    case ("java/lang/ThreadMethods", "group", _): return "spacebound_thread_group"
    case ("java/lang/ThreadMethods", "isTerminated", _): return "spacebound_thread_is_terminated"
    case ("java/lang/ThreadMethods", "threads", _): return "spacebound_thread_list"
    case ("java/lang/ThreadMethods", "takeTrace", _): return "spacebound_thread_take_trace"
    case ("java/lang/SystemMethods", "setProperties0", _): return "spacebound_system_set_properties"
    case ("java/lang/ProcessHandleImpl", "getCurrentPid0", _): return "spacebound_process_current"
    case ("java/lang/ProcessHandleImpl", "isAlive0", _): return "spacebound_process_start"
    case ("java/lang/ProcessHandleImpl", "parent0", _): return "spacebound_process_parent"
    case ("java/lang/ProcessHandleImpl", "destroy0", _): return "spacebound_process_signal"
    case ("java/lang/ProcessHandleImpl$InfoMethods", "texts", _): return "spacebound_process_texts"
    case ("java/lang/ProcessHandleImpl$InfoMethods", "start", _): return "spacebound_process_start"
    case ("java/lang/ProcessHandleImpl$InfoMethods", "time", _): return "spacebound_process_time"
    case ("sun/management/ThreadImplMethods", "monitorHolder", _): return "spacebound_management_monitor_holder"
    case ("sun/management/ThreadImplMethods", "monitorAwaited", _): return "spacebound_management_monitor_awaited"
    case ("sun/management/ThreadImplMethods", "monitorOf", _): return "spacebound_management_monitor_of"
    case ("sun/management/ThreadImplMethods", "cpuTime", "(Ljava/lang/Thread;Z)J"):
        return "spacebound_management_cpu_time"
    case ("sun/management/ThreadImplMethods", "ownedLocks", _): return "spacebound_management_owned"
    case ("sun/management/ThreadImplMethods", "waits", _): return "spacebound_management_waits"
    case ("sun/management/VMManagementImpl", "getVersion0", _): return "spacebound_management_version"
    case ("sun/management/VMManagementImpl", "getUptime0", _): return "spacebound_management_uptime"
    case ("sun/management/VMManagementImpl", "getStartupTime", _): return "spacebound_management_start"
    case ("sun/management/VMManagementImpl", "getProcessId", _): return "spacebound_process_id"
    case ("sun/management/VMManagementImpl", "getAvailableProcessors", _): return "spacebound_management_processors"
    case ("sun/management/VMManagementImpl", "getLiveThreadCount", _): return "spacebound_management_live_threads"
    case ("sun/management/VMManagementImpl", "getDaemonThreadCount", _): return "spacebound_management_daemons"
    case ("sun/management/VMManagementImpl", "getPeakThreadCount", _): return "spacebound_management_peak_threads"
    case ("sun/management/VMManagementImpl", "getTotalThreadCount", _): return "spacebound_management_all_threads"
    case ("sun/management/ThreadImpl", "resetPeakThreadCount0", _): return "spacebound_management_reset_peak"
    case ("sun/management/VMManagementImpl", "isThreadCpuTimeEnabled", _): return "spacebound_management_on"
    // The times of waiting and the memory of single threads are not measured, and nothing is printed.
    case ("sun/management/VMManagementImpl", "isThreadContentionMonitoringEnabled", _),
        ("sun/management/VMManagementImpl", "isThreadAllocatedMemoryEnabled", _),
        ("sun/management/VMManagementImpl", "getVerboseClass", _), ("sun/management/VMManagementImpl", "getVerboseGC", _):
        return "spacebound_management_off"
    case ("sun/management/VMManagementImpl", "getTotalClassCount", _): return "spacebound_management_classes"
    case ("sun/management/VMManagementImpl", "getUnloadedClassCount", _): return "spacebound_management_unloaded"
    // A native program gets no options for a JVM.
    case ("sun/management/VMManagementImpl", "getVmArguments0", _): return "spacebound_management_no_options"
    case ("sun/management/GarbageCollectorImpl", "getCollectionCount", _): return "spacebound_management_collections"
    case ("com/sun/management/internal/OperatingSystemImpl", _, _): return systemFunctions[name]
    case ("jdk/internal/platform/CgroupMetrics", "isUseContainerSupport", _): return "spacebound_system_uses_containers"
    case ("jdk/internal/platform/CgroupMetrics", "isContainerized0", _): return "spacebound_system_is_container"
    case ("jdk/internal/platform/CgroupMetrics", "getTotalMemorySize0", _): return "spacebound_system_memory"
    case ("jdk/internal/platform/CgroupMetrics", "getTotalSwapSize0", _): return "spacebound_system_swap"
    case ("java/io/Console", "ttyStatus", _), ("java/io/ConsoleMethods", "ttyStatus", _): return "spacebound_console_status"
    case ("java/io/Console", "encoding", _): return "spacebound_console_encoding"
    case ("java/io/RandomAccessFile", "open0", _): return "spacebound_fd_open_random"
    case ("java/io/RandomAccessFile", "read0", _): return "spacebound_fd_read_byte"
    case ("java/io/RandomAccessFile", "readBytes0", _): return "spacebound_fd_read"
    case ("java/io/RandomAccessFile", "write0", _): return "spacebound_fd_write_random_byte"
    case ("java/io/RandomAccessFile", "writeBytes0", _): return "spacebound_fd_write_random"
    case ("java/io/RandomAccessFile", "getFilePointer", _): return "spacebound_fd_position"
    case ("java/io/RandomAccessFile", "seek0", _): return "spacebound_fd_seek"
    case ("java/io/RandomAccessFile", "length0", _): return "spacebound_fd_length"
    case ("java/io/RandomAccessFile", "setLength0", _): return "spacebound_fd_set_length"
    case ("java/io/FileDescriptor", "sync0", _): return "spacebound_fd_sync"
    case ("java/io/FileDescriptor", "close0", _): return "spacebound_fd_close"
    // JDKs from 24 on call most of these `unchecked...`.
    case (javaLangAccess, "uncheckedCountPositives", _), (javaLangAccess, "countPositives", _):
        return "spacebound_count_positives"
    case (threadLocalRandomAccess, "nextSecondaryThreadLocalRandomSeed", _): return "spacebound_secondary_seed"
    // From JDK 27 on.
    case (javaLangAccess, "nativeThreadID", _): return "spacebound_thread_native_id"
    case (javaLangAccess, "setThreadNativeID", _): return "spacebound_thread_set_native_id"
    case (javaLangAccess, "bytesCompatible", _): return "spacebound_bytes_incompatible"
    case (javaLangAccess, "uncheckedGetUTF16Char", _): return "spacebound_utf16_get_char"
    case (javaLangAccess, "uncheckedPutCharUTF16", _): return "spacebound_utf16_put_char"
    case (javaLangAccess, "getEnumConstantsShared", _): return "spacebound_access_enum_constants"
    case ("java/lang/Class", "getEnumConstants", _): return "spacebound_enum_constants"
    case (javaLangAccess, "fastUUID", _): return "spacebound_uuid_text"
    case (javaLangAccess, "decodeASCII", _), (javaLangAccess, "uncheckedDecodeASCII", _): return "spacebound_decode_ascii"
    case (javaLangAccess, "encodeASCII", _), (javaLangAccess, "uncheckedEncodeASCII", _): return "spacebound_encode_ascii"
    // From JDK 26 on. A reflected member is the same object for every caller.
    case ("jdk/internal/reflect/ReflectionFactory", "copyMethod", _),
        ("jdk/internal/reflect/ReflectionFactory", "copyConstructor", _):
        return "spacebound_reflect_same_member"
    case ("jdk/internal/foreign/Utils", "checkNonNegativeArgument", _): return "spacebound_check_non_negative"
    case (javaLangAccess, "countNonZeroAscii", _): return "spacebound_count_nonzero_ascii"
    case (javaLangAccess, "inflateBytesToChars", _), (javaLangAccess, "uncheckedInflateBytesToChars", _): return "spacebound_inflate_bytes"
    case (scopedMemoryAccess, "copyMemory", _): return "spacebound_memory_copy"
    case (scopedMemoryAccess, "copySwapMemory", _): return "spacebound_memory_copy_swapped"
    case (scopedMemoryAccess, "vectorizedMismatch", _): return "spacebound_memory_mismatch"
    case (scopedMemoryAccess, "getShortUnaligned", _): return "spacebound_memory_get_short"
    case (scopedMemoryAccess, "getCharUnaligned", _): return "spacebound_memory_get_char"
    case (scopedMemoryAccess, "getIntUnaligned", _): return "spacebound_memory_get_int"
    case (scopedMemoryAccess, "getLongUnaligned", _): return "spacebound_memory_get_long"
    case (scopedMemoryAccess, "putShortUnaligned", _), (scopedMemoryAccess, "putCharUnaligned", _):
        return "spacebound_memory_put_short"
    case (scopedMemoryAccess, "putIntUnaligned", _): return "spacebound_memory_put_int"
    case (scopedMemoryAccess, "putLongUnaligned", _): return "spacebound_memory_put_long"
    case (fileDescriptorAccess, "get", _): return "spacebound_fd_access_get"
    case (fileDescriptorAccess, "set", _): return "spacebound_fd_access_set"
    case (fileDescriptorAccess, "getAppend", _): return "spacebound_fd_access_get_append"
    case (fileDescriptorAccess, "setAppend", _): return "spacebound_fd_access_set_append"
    case (fileDescriptorAccess, "close", _): return "spacebound_fd_access_close"
    // Only platform threads exist.
    case ("java/lang/Thread", "isVirtual", _): return "spacebound_thread_is_virtual"
    case ("jdk/internal/misc/Unsafe", "storeFence", _),
        ("jdk/internal/misc/Unsafe", "storeStoreFence", _):
        return "spacebound_store_fence"
    case ("jdk/internal/misc/Unsafe", "loadFence", _): return "spacebound_load_fence"
    case (javaLangAccess, "allowSecurityManager", _): return "spacebound_allow_security_manager"
    // From JDK 22 on. A thread here is its own carrier.
    case (javaLangAccess, "currentCarrierThread", _), ("java/lang/Thread", "currentCarrierThread", _):
        return "spacebound_current_thread"
    default: return nil
    }
}

/// `ByteArray` reads and writes big-endian numbers through `VarHandle`s.
func byteArrayFunction(owner: String, name: String) -> String? {
    guard owner == "jdk/internal/util/ByteArray" else { return nil }
    switch name {
    case "getShort": return "spacebound_bytes_get_short"
    case "getChar", "getUnsignedShort": return "spacebound_bytes_get_char"
    case "getInt", "getFloatRaw", "getFloat": return "spacebound_bytes_get_int"
    case "getLong", "getDoubleRaw", "getDouble": return "spacebound_bytes_get_long"
    case "setShort", "setChar", "setUnsignedShort": return "spacebound_bytes_put_short"
    case "setInt", "setFloatRaw": return "spacebound_bytes_put_int"
    case "setLong", "setDoubleRaw": return "spacebound_bytes_put_long"
    case "setFloat": return "spacebound_bytes_put_float"
    case "setDouble": return "spacebound_bytes_put_double"
    default: return nil
    }
}

let javaLangAccess = "jdk/internal/access/JavaLangAccess"
let javaLangRefAccess = "jdk/internal/access/JavaLangRefAccess"
let scopedMemoryAccess = "jdk/internal/misc/ScopedMemoryAccess"
/// What picks a place in the cache of `ScopedValue`.
let threadLocalRandomAccess = "jdk/internal/access/JavaUtilConcurrentTLRAccess"

/// These objects are null here: their methods are hooks that take the place
/// of a call through the object.
func ignoresReceiver(owner: String) -> Bool {
    [
        javaLangAccess, javaLangRefAccess, scopedMemoryAccess, threadLocalRandomAccess, "jdk/internal/misc/Unsafe",
        fileDescriptorAccess, "sun/util/logging/PlatformLogger",
        javaNioAccess, perfCounter, threadContainer,
        "jdk/internal/access/JavaObjectInputStreamAccess",
    ].contains(owner)
}

/// Native methods of these classes work on the number in a `FileDescriptor`:
/// the receiver, or the object in its `fd` field.
func passesDescriptor(owner: String) -> Bool {
    [
        "java/io/FileInputStream", "java/io/FileOutputStream", "java/io/FileDescriptor", "java/io/RandomAccessFile",
    ].contains(owner)
}

/// Static methods with nothing to do in a native image: field IDs for JNI,
/// support for virtual threads, and cleanup for a file whose stream was dropped without `close`.
func isStreamNoOp(owner: String, name: String) -> Bool {
    // They tell the JVM where the native code of a class and its fields are.
    if ["registerNatives", "initIDs"].contains(name), isPlatformClassName(owner) { return true }
    // What the native code would tell the class about itself stays as it is.
    if owner == "java/lang/ProcessHandleImpl" && name == "initNative" || owner == "java/lang/ProcessImpl" && name == "init"
        || owner == "sun/management/VMManagementImpl" && name == "initOptionalSupportFields"
        || owner == "com/sun/management/internal/OperatingSystemImpl" && name == "initialize0"
    { return true }
    switch (owner, name) {
    case ("java/util/zip/ZipUtils", "loadLibrary"),
        // Keeps an object in a register for the JVM's walk over the stack.
        ("java/security/AccessController", "ensureMaterializedForStackWalk"),
        ("java/lang/Thread", "ensureMaterializedForStackWalk"),
        ("jdk/internal/misc/VM", "initialize"),
        // Calendars that files in the JDK's directory describe.
        ("java/time/chrono/HijrahChronology", "registerCustomChrono"),
        // Only prints, for a property.
        ("sun/util/locale/provider/LocaleResources", "trace"), ("java/util/ResourceBundle", "trace"),
        // Asks whether the caller's module names the service.
        (serviceLoader, "checkCaller"),
        ("java/io/FileCleanable", "register"), ("java/io/FileCleanable", "unregister"),
        ("jdk/internal/misc/Blocker", "end"),
        ("java/lang/ThreadLocal", "dumpStackIfVirtualThread"),
        ("java/lang/ref/Finalizer", "reportComplete"),
        // Keeps a virtual thread on its carrier, from JDK 24 on. A thread here
        // never leaves one.
        ("jdk/internal/vm/Continuation", "pin"), ("jdk/internal/vm/Continuation", "unpin"),
        ("jdk/internal/vm/ContinuationSupport", "pinIfSupported"),
        ("jdk/internal/vm/ContinuationSupport", "unpinIfSupported"):
        return true
    default: return isFileSystemNoOp(owner: owner, name: name)
    }
}

extension MethodEmitter {
    /// The address of the number inside a `FileDescriptor`.
    mutating func descriptorAddress(receiver: String, owner: String, offset: Int) throws -> String {
        let descriptorClass = "java/io/FileDescriptor"
        guard owner != descriptorClass else { return try fieldAddress("fd:I", of: owner, in: receiver, offset: offset) }
        let holder = try fieldAddress("fd:L\(descriptorClass);", of: owner, in: receiver, offset: offset)
        let object = fresh("%fdo")
        emit("  \(object) = load ptr, ptr \(holder)")
        return try fieldAddress("fd:I", of: descriptorClass, in: object, offset: offset)
    }
}

extension MethodEmitter {
    /// `new String(...)`. The object is a placeholder until the runtime has
    /// made the text; see `replaceUninitializedString`.
    mutating func emitStringInit(
        descriptor: String, parsed: ParsedMethodDescriptor, depth: inout Int, offset: Int
    ) throws {
        let function: String
        switch descriptor {
        case "()V": function = "spacebound_string_new_empty"
        case "(Ljava/lang/String;)V": function = "spacebound_string_new_copy"
        case "(Ljava/lang/StringBuilder;)V", "(Ljava/lang/StringBuffer;)V":
            function = "spacebound_string_new_from_builder"
        case "([III)V": function = "spacebound_string_from_points"
        case "([B)V": function = "spacebound_string_decode"
        case "([BI)V": function = "spacebound_string_from_high_byte"
        case "([BIII)V": function = "spacebound_string_from_latin1"
        case "([BII)V": function = "spacebound_string_decode_range"
        case "([BLjava/lang/String;)V": function = "spacebound_string_decode_named"
        case "([BIILjava/lang/String;)V": function = "spacebound_string_decode_range_named"
        case "([BLjava/nio/charset/Charset;)V": function = "spacebound_string_decode_cs"
        case "([BIILjava/nio/charset/Charset;)V": function = "spacebound_string_decode_range_cs"
        default: throw fail("unsupported String constructor \(descriptor)", at: offset)
        }
        var arguments: [String] = []
        for parameter in parsed.parameters.reversed() {
            if parameter == .int {
                arguments.insert("i32 \(try popIntSlot(depth: &depth))", at: 0)
            } else {
                arguments.insert("ptr \(try popRefSlot(depth: &depth))", at: 0)
            }
        }
        let placeholder = try popRefSlot(depth: &depth)
        declares.insert("declare ptr @\(function)(\(llvmArgTypes(parsed.parameters, isStatic: true)))")
        let text = fresh("%ns")
        emit("  \(text) = call ptr @\(function)(\(arguments.joined(separator: ", ")))")
        try replaceUninitializedString(placeholder, with: text, depth: depth, at: offset)
    }
}

/// The two fields of `Thread` that `ThreadLocal` uses. The runtime lays out
/// `Thread` itself.
func isThreadLocalsField(owner: String, name: String) -> Bool {
    owner == "java/lang/Thread" && (name == "threadLocals" || name == "inheritableThreadLocals")
}

/// The map that `ClassValue` keeps in a field of `Class`.
func isClassValueField(owner: String, name: String) -> Bool {
    owner == "java/lang/Class" && name == "classValueMap"
}

extension MethodEmitter {
    mutating func emitClassValueField(isStore: Bool, depth: inout Int, offset: Int) throws {
        if isStore {
            let map = try popRefSlot(depth: &depth)
            let type = try popReceiverNonNull(depth: &depth, offset: offset)
            declares.insert("declare void @spacebound_class_set_value_map(ptr, ptr)")
            emit("  call void @spacebound_class_set_value_map(ptr \(type), ptr \(map))")
        } else {
            let type = try popReceiverNonNull(depth: &depth, offset: offset)
            let map = fresh("%cvm")
            declares.insert("declare ptr @spacebound_class_value_map(ptr)")
            emit("  \(map) = call ptr @spacebound_class_value_map(ptr \(type))")
            pushPtr(map, depth: &depth)
        }
    }
}

extension MethodEmitter {
    mutating func emitThreadLocalsField(name: String, isStore: Bool, depth: inout Int, offset: Int) throws {
        let inheritable = name == "inheritableThreadLocals" ? 1 : 0
        guard isStore else {
            let thread = try popReceiverNonNull(depth: &depth, offset: offset)
            let map = fresh("%tlm")
            declares.insert("declare ptr @spacebound_thread_locals(ptr, i32)")
            emit("  \(map) = call ptr @spacebound_thread_locals(ptr \(thread), i32 \(inheritable))")
            pushPtr(map, depth: &depth)
            return
        }
        let map = try popRefSlot(depth: &depth)
        let thread = try popReceiverNonNull(depth: &depth, offset: offset)
        var copier = "null"
        if inheritable == 1 {
            // Runs in the constructor of each later thread.
            let descriptor =
                "(Ljava/lang/ThreadLocal$ThreadLocalMap;)Ljava/lang/ThreadLocal$ThreadLocalMap;"
            let mangled = mangleMethod(
                className: "java/lang/ThreadLocal", name: "createInheritedMap", descriptor: descriptor)
            let parsed = try parseMethodDescriptor(descriptor)
            declares.insert(llvmDeclare(
                mangled: mangled, returns: parsed.returns, params: parsed.parameters, isStatic: true))
            copier = "@\(mangled)"
        }
        declares.insert("declare void @spacebound_thread_set_locals(ptr, ptr, i32, ptr)")
        emit(
            "  call void @spacebound_thread_set_locals(ptr \(thread), ptr \(map), i32 \(inheritable), ptr \(copier))")
    }
}

extension MethodEmitter {
    /// Pops `System.out` or `System.err`, and gives the number that the runtime
    /// knows it by.
    mutating func popPrintStream(depth: inout Int, offset: Int) throws -> String {
        let stream = try popReceiverNonNull(depth: &depth, offset: offset)
        return printStreamNumber(stream)
    }

    mutating func printStreamNumber(_ stream: String) -> String {
        let field = fresh("%psf")
        emit("  \(field) = getelementptr inbounds %spacebound_print_stream_t, ptr \(stream), i32 0, i32 1")
        let number = fresh("%psn")
        emit("  \(number) = load i32, ptr \(field)")
        return number
    }

    /// Whether the image has the JDK's class instead of a stand-in in the
    /// runtime. `PrintStream` is loaded for any class in the inputs that extends
    /// it, but compiled only as `needsPrintStreamClass` says.
    func hasJDKVersion(_ owner: String) -> Bool {
        context.hierarchy.isLoaded(owner)
            && (owner != printStreamClass || context.compiledMethods?.contains(printStreamMethods[2]) ?? true)
    }

    /// What `System.out` or `System.err` is now. Only a program with the JDK's
    /// `PrintStream` can have changed it.
    mutating func standardStream(_ name: String) -> String {
        guard hasJDKVersion(printStreamClass) else { return "@spacebound_system_\(name)" }
        let now = fresh("%std")
        emit("  \(now) = load atomic ptr, ptr @spacebound_system_\(name)_now acquire, align 8")
        return now
    }

    /// Whether an object, which may be null, is `System.out` or `System.err`.
    mutating func isStandardStream(_ object: String) -> String {
        let isOut = fresh("%std")
        let isErr = fresh("%std")
        let either = fresh("%std")
        emit("  \(isOut) = icmp eq ptr \(object), @spacebound_system_out")
        emit("  \(isErr) = icmp eq ptr \(object), @spacebound_system_err")
        emit("  \(either) = or i1 \(isOut), \(isErr)")
        return either
    }

    /// Runs one of two pieces of code: for `System.out` and `System.err`, or for
    /// a stream that the program made.
    mutating func emitForPrintStream(
        _ stream: String, standard: (inout MethodEmitter) throws -> Void, made: (inout MethodEmitter) throws -> Void
    ) throws {
        let isStandard = isStandardStream(stream)
        let first = fresh("%StdStream")
        let second = fresh("%OwnStream")
        let done = fresh("%StdDone")
        emit("  br i1 \(isStandard), label \(first), label \(second)")
        emit("\(first.dropFirst()):")
        try standard(&self)
        emit("  br label \(done)")
        emit("\(second.dropFirst()):")
        try made(&self)
        emit("  br label \(done)")
        emit("\(done.dropFirst()):")
    }

    /// A call on a `PrintStream` in a program that has the JDK's class. The
    /// runtime prints to `System.out` and `System.err`. For a method that it
    /// does not have, one of the JDK's streams takes their place.
    mutating func emitPrintStreamCall(
        insn: Instruction, name: String, descriptor: String, parsed: ParsedMethodDescriptor, depth: inout Int
    ) throws {
        let position = depth - parsed.parameters.count - 1
        guard position >= 0 else { throw fail("operand stack underflow", at: insn.offset) }
        let raw = fresh("%std")
        emit("  \(raw) = load i64, ptr \(slot(position))")
        let stream = try emitNullCheck(raw, offset: insn.offset)
        let before = depth
        func call(_ emitter: inout MethodEmitter, _ depth: inout Int) throws {
            try emitter.emitVirtualCall(
                insn: insn, owner: printStreamClass, name: name, descriptor: descriptor, parsed: parsed,
                depth: &depth)
        }
        guard isIntrinsic(owner: printStreamClass, name: name, descriptor: descriptor, isStatic: false) else {
            let convert = fresh("%StdStream")
            let done = fresh("%StdDone")
            let isStandard = isStandardStream(stream)
            emit("  br i1 \(isStandard), label \(convert), label \(done)")
            emit("\(convert.dropFirst()):")
            let file = fresh("%std")
            let number = printStreamNumber(stream)
            emit("  \(file) = add i32 \(number), 1")
            var object = try emitJavaNew(printStreamMethods[0], ["i32 \(file)"], offset: insn.offset)
            object = try emitJavaNew(printStreamMethods[1], ["ptr \(object)"], offset: insn.offset)
            object = try emitJavaNew(printStreamMethods[2], ["ptr \(object)", "i32 1"], offset: insn.offset)
            var top = position
            pushPtr(object, depth: &top)
            emit("  br label \(done)")
            emit("\(done.dropFirst()):")
            try call(&self, &depth)
            return
        }
        try emitForPrintStream(stream) { emitter in
            var depth = before
            try emitter.emitIntrinsic(
                insn: insn, owner: printStreamClass, name: name, descriptor: descriptor, parsed: parsed,
                depth: &depth)
        } made: { emitter in
            var depth = before
            try call(&emitter, &depth)
        }
        depth = position
    }

    /// `System.out` and `System.err` have no methods of `OutputStream`. A call that
    /// uses one as such gets a stream that writes to the same file.
    mutating func emitStandardStreamObjects(
        parameters: [JvmType], owner: String?, stack: [JvmType], depth: Int, offset: Int
    ) throws {
        let outputStream = JvmType.object("java/io/OutputStream")
        guard context.hierarchy.isLoaded(standardStreamMethods[0].className) else { return }
        let types = (owner.map { [.object($0)] } ?? []) + parameters
        for (index, type) in types.enumerated() where type == outputStream {
            let position = depth - types.count + index
            guard stack.indices.contains(position), stack[position] == .object("java/io/PrintStream") else { continue }
            let marker = fresh("%std")
            emit("  \(marker) = load ptr, ptr \(slot(position))")
            let isMarker = isStandardStream(marker)
            let convert = fresh("%StdStream")
            let done = fresh("%StdDone")
            emit("  br i1 \(isMarker), label \(convert), label \(done)")
            emit("\(String(convert.dropFirst())):")
            let number = printStreamNumber(marker)
            let file = fresh("%std")
            emit("  \(file) = add i32 \(number), 1")
            let descriptor = try emitJavaNew(standardStreamMethods[0], ["i32 \(file)"], offset: offset)
            let stream = try emitJavaNew(standardStreamMethods[1], ["ptr \(descriptor)"], offset: offset)
            let value = fresh("%std")
            emit("  \(value) = ptrtoint ptr \(stream) to i64")
            emit("  store i64 \(value), ptr \(slot(position))")
            emit("  br label \(done)")
            emit("\(String(done.dropFirst())):")
        }
    }
}

/// What `OperatingSystemMXBean` tells about the computer and the program.
private let systemFunctions = [
    "getCommittedVirtualMemorySize0": "spacebound_system_virtual", "getFreeMemorySize0": "spacebound_system_free_memory",
    "getFreeSwapSpaceSize0": "spacebound_system_free_swap", "getMaxFileDescriptorCount0": "spacebound_system_most_files",
    "getOpenFileDescriptorCount0": "spacebound_system_open_files", "getProcessCpuTime0": "spacebound_system_own_time",
    "getProcessCpuLoad0": "spacebound_system_own_load", "getCpuLoad0": "spacebound_system_load",
    "getTotalMemorySize0": "spacebound_system_memory_of", "getTotalSwapSpaceSize0": "spacebound_system_swap_of",
    "getSingleCpuLoad0": "spacebound_system_load_of_one", "getHostConfiguredCpuCount0": "spacebound_system_processors",
    "getHostOnlineCpuCount0": "spacebound_system_online_processors",
    "getHostTotalCpuTicks0": "spacebound_system_all_time",
]
