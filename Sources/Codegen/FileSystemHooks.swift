import Analysis
import ClassFile

private let unixNatives = "sun/nio/fs/UnixNativeDispatcher"
private let bsdNatives = "sun/nio/fs/BsdNativeDispatcher"
private let unixException = "sun/nio/fs/UnixException"
private let fileAttributes = "sun/nio/fs/UnixFileAttributes"
private let storeAttributes = "sun/nio/fs/UnixFileStoreAttributes"
private let nativeBuffer = "sun/nio/fs/NativeBuffer"
private let fileClass = "java/io/File"

/// `java.io.File` and `java.nio.file` compile from the JDK's bytecode. These
/// are the native methods behind them, the memory outside the heap that holds
/// their arguments, and the random numbers in the names of temporary files.
func fileSystemFunction(owner: String, name: String, descriptor: String) -> String? {
    switch owner {
    case unixNatives:
        let plain = name.hasSuffix("0") ? String(name.dropLast()) : name
        let natives = [
            "getcwd", "open0", "close0", "link0", "unlink0", "rename0", "mkdir0", "rmdir0", "readlink0",
            "realpath0", "symlink0", "stat0", "lstat0", "fstat0", "access0", "chown0", "lchown0", "fchown0",
            "chmod0", "fchmod0", "utimes0", "futimes0", "futimens0", "lutimes0", "opendir0", "closedir",
            "readdir0", "read0", "write0", "getpwuid", "getgrgid", "getpwnam0", "getgrnam0", "strerror", "init",
            "statvfs0",
        ]
        // `close`, `chown` and others also name the Java method that calls
        // the native one; `fchown0` and `closedir` do not differ that way.
        return natives.contains(name) ? "spacebound_nio_\(plain)" : nil
    case bsdNatives:
        switch name {
        case "clonefile0", "setattrlist0", "fsetattrlist0": return "spacebound_nio_\(name.dropLast())"
        default: return nil
        }
    case "sun/nio/fs/NativeBuffers":
        return name == "releaseNativeBuffer" ? "spacebound_native_buffer_free" : nil
    case "sun/nio/fs/UnixFileSystem": return name == "bufferedCopy0" ? "spacebound_nio_buffered_copy" : nil
    case "java/io/UnixFileSystem": return unixFileSystemFunction(name)
    case "sun/nio/ch/UnixFileDispatcherImpl":
        return [
            "read0": "spacebound_channel_read", "pread0": "spacebound_channel_pread",
            "write0": "spacebound_channel_write", "pwrite0": "spacebound_channel_pwrite",
            "force0": "spacebound_channel_force", "seek0": "spacebound_channel_seek",
            "truncate0": "spacebound_channel_truncate", "size0": "spacebound_channel_size",
            "lock0": "spacebound_channel_lock", "release0": "spacebound_channel_release",
            "closeIntFD": "spacebound_channel_close",
        ][name]
    // On macOS, with F_FULLFSYNC.
    case "sun/nio/ch/FileDispatcherImpl": return name == "force0" ? "spacebound_channel_force" : nil
    case "sun/nio/ch/IOUtil":
        return ["fdVal": "spacebound_channel_number", "setfdVal": "spacebound_channel_set_number"][name]
    case fileKey: return name == "init" ? "spacebound_channel_file_key" : nil
    case javaNioAccess:
        return [
            "hasSession": "spacebound_buffer_has_session", "isThreadConfined": "spacebound_buffer_has_session",
            "acquireSession": "spacebound_buffer_session", "releaseSession": "spacebound_buffer_session",
            "getBufferAddress": "spacebound_buffer_address",
        ][name]
    // Corretto's own addition: it fills memory in steps.
    case "java/nio/Bits" where name == "setMemory": return "spacebound_bits_set_memory"
    case "sun/nio/ch/Util", "java/nio/Bits": return name == "pageSize" ? "spacebound_page_size" : nil
    case "java/lang/ref/Cleaner": return name == "register" ? "spacebound_cleaner_register" : nil
    case "java/lang/ref/Cleaner$Cleanable": return name == "clean" ? "spacebound_cleaner_clean" : nil
    case "java/security/SecureRandom":
        switch (name, descriptor) {
        case ("<init>", "()V"): return "spacebound_secure_random_init"
        case ("nextLong", "()J"): return "spacebound_secure_random_long"
        case ("nextInt", "()I"): return "spacebound_secure_random_int"
        case ("nextBytes", "([B)V"): return "spacebound_secure_random_bytes"
        default: return nil
        }
    case "jdk/internal/util/StaticProperty":
        return ["userDir", "userHome", "userName", "javaIoTmpDir", "jnuEncoding"].contains(name)
            ? "spacebound_static_property" : nil
    case unsafeOwner:
        switch (name, descriptor) {
        case ("allocateMemory", "(J)J"): return "spacebound_unsafe_allocate"
        case ("freeMemory", "(J)V"): return "spacebound_unsafe_free"
        case ("getByte", "(J)B"): return "spacebound_unsafe_get_byte"
        case ("putByte", "(JB)V"): return "spacebound_unsafe_put_byte"
        case ("setMemory", "(JJB)V"): return "spacebound_unsafe_set_memory"
        case ("copyMemory", "(Ljava/lang/Object;JLjava/lang/Object;JJ)V"):
            return "spacebound_unsafe_copy_memory"
        case ("pageSize", "()I"): return "spacebound_unsafe_page_size"
        default: return nil
        }
    default: return nil
    }
}

private func unixFileSystemFunction(_ name: String) -> String? {
    switch name {
    case "canonicalize0": return "spacebound_ufs_canonicalize"
    case "getBooleanAttributes0": return "spacebound_ufs_attributes"
    case "checkAccess0": return "spacebound_ufs_check_access"
    case "getLastModifiedTime0": return "spacebound_ufs_last_modified"
    case "getLength0": return "spacebound_ufs_length"
    case "setPermission0": return "spacebound_ufs_set_permission"
    case "createFileExclusively0": return "spacebound_ufs_create_exclusively"
    case "delete0": return "spacebound_ufs_delete"
    case "list0": return "spacebound_ufs_list"
    case "createDirectory0": return "spacebound_ufs_create_directory"
    case "rename0": return "spacebound_ufs_rename"
    case "setLastModifiedTime0": return "spacebound_ufs_set_last_modified"
    case "setReadOnly0": return "spacebound_ufs_set_read_only"
    case "getSpace0": return "spacebound_ufs_space"
    case "getNameMax0": return "spacebound_ufs_name_max"
    default: return nil
    }
}

/// The system property behind a method of `StaticProperty`.
func staticProperty(owner: String, name: String) -> String? {
    guard owner == "jdk/internal/util/StaticProperty" else { return nil }
    switch name {
    case "userDir": return "user.dir"
    case "userHome": return "user.home"
    case "userName": return "user.name"
    case "javaIoTmpDir": return "java.io.tmpdir"
    case "jnuEncoding": return "sun.jnu.encoding"
    default: return nil
    }
}

/// Parts of the file system classes with nothing to do here: loading the
/// native library, and extended attributes, which are not supported.
func isFileSystemNoOp(owner: String, name: String) -> Bool {
    switch (owner, name) {
    // Questions to a security manager.
    case ("sun/reflect/misc/ReflectUtil", "checkPackageAccess"),
        ("sun/reflect/misc/ReflectUtil", "conservativeCheckMemberAccess"): return true
    case ("jdk/internal/loader/BootLoader", "loadLibrary"), (bsdNatives, "initIDs"),
        ("java/io/UnixFileSystem", "initIDs"), ("java/io/FileCleanable", "cleanupClose0"),
        ("sun/nio/ch/IOUtil", "initIDs"), ("sun/nio/ch/FileKey", "initIDs"), ("sun/nio/ch/FileDispatcherImpl", "init0"),
        ("java/nio/Bits", "reserveMemory"), ("java/nio/Bits", "unreserveMemory"),
        // An interrupt does not close the channel a thread is blocked on.
        ("java/nio/channels/spi/AbstractInterruptibleChannel", "blockedOn"),
        ("sun/nio/fs/UnixUserDefinedFileAttributeView", "copyExtendedAttributes"):
        return true
    default: return isNetworkNoOp(owner: owner, name: name)
    }
}

/// Runtime functions that replace a call only in one class of the JDK. The
/// receiver, which may be null, comes first.
func callerFunction(caller: String, owner: String, name: String, descriptor: String) -> String? {
    if ["java/util/Date", "java/text/SimpleDateFormat", "java/util/TimeZone"].contains(owner),
        !headerWriters.contains(caller)
    {
        return timeCallerFunction(caller: caller, owner: owner, name: name)
            ?? springCallerFunction(caller: caller, owner: owner, name: name, descriptor: descriptor)
    }
    switch (caller, owner, name) {
    // `UnixFileSystem` reads its separators from the system properties, which
    // exist only in the runtime.
    case ("java/io/UnixFileSystem", "java/util/Properties", "getProperty"): return "spacebound_property_of"
    // The table of content types is in the runtime, not in a resource.
    case ("java/net/URLConnection$1", "java/net/FileNameMap", "getContentTypeFor"):
        return "spacebound_content_type"
    // A date in a header.
    case (_, "java/util/Date", "<init>"): return "spacebound_header_date_init"
    case (_, "java/text/SimpleDateFormat", "<init>"): return "spacebound_header_format_init"
    case (_, "java/text/SimpleDateFormat", "setTimeZone"):
        return "spacebound_header_format_set_zone"
    case (_, "java/text/SimpleDateFormat", "format"): return "spacebound_header_date_format"
    case (_, "java/util/TimeZone", "getTimeZone"): return "spacebound_header_zone"
    case ("sun/reflect/generics/factory/CoreReflectionFactory", "java/lang/Class", "forName"):
        return "spacebound_class_for_generic_type"
    default:
        return timeCallerFunction(caller: caller, owner: owner, name: name)
            ?? loaderCallerFunction(caller: caller, owner: owner, name: name)
            ?? threadPoolCallerFunction(caller: caller, owner: owner, name: name)
            ?? networkCallerFunction(caller: caller, owner: owner, name: name)
            ?? numberFormatCallerFunction(caller: caller, owner: owner, name: name)
            ?? springCallerFunction(caller: caller, owner: owner, name: name, descriptor: descriptor)
    }
}

/// They put the date a file changed in a header.
private let headerWriters = [
    "sun/net/www/protocol/file/FileURLConnection", "sun/net/www/protocol/http/HttpURLConnection",
]

/// Whether `new` makes the runtime's date for a header.
func isHeaderDate(caller: String, name: String) -> Bool {
    headerWriters.contains(caller) && ["java/util/Date", "java/text/SimpleDateFormat"].contains(name)
}

/// Holds a device and an inode, which its native method finds.
let fileKey = "sun/nio/ch/FileKey"

/// `IOUtil` asks for the memory of a buffer this way. The object is null, and
/// its methods are hooks; see `ignoresReceiver`.
/// Reads `Files.lines`.
let linesSpliterator = "java/nio/file/FileChannelLinesSpliterator"

let javaNioAccess = "jdk/internal/access/JavaNioAccess"

/// This object is null too, and its methods are hooks on a field of the
/// descriptor.
let fileDescriptorAccess = "jdk/internal/access/JavaIOFileDescriptorAccess"

/// The size of the header before element 0 of an array.
let arrayHeaderSize = 16

func fileSystemAnswer(owner: String, name: String) -> Int? {
    switch (owner, name) {
    // The default file system is the platform's. A property could name
    // another class.
    case ("jdk/internal/misc/VM", "isModuleSystemInited"): return 0
    case ("java/nio/file/FileSystems$DefaultFileSystemHolder", "defaultFileSystem"): return 0
    // Each buffer is freed after use instead of kept for the thread.
    case ("sun/nio/fs/NativeBuffers", "getNativeBufferFromCache"): return 0
    case ("jdk/internal/ref/CleanerFactory", "cleaner"): return 0
    // See `callerFunction`.
    case ("sun/net/www/MimeTable", "loadTable"): return 0
    // See `callerFunction`.
    case ("sun/security/action/GetPropertyAction", "privilegedGetProperties"): return 0
    // Buffers outside the heap for one read or write are not kept either.
    case ("sun/nio/ch/Util", "isBufferTooLarge"): return 1
    case ("jdk/internal/misc/VM", "isDirectMemoryPageAligned"): return 0
    case ("java/nio/Bits", "unaligned"): return 1
    case ("sun/nio/ch/NativeThread", "current"), ("sun/nio/ch/NativeThread", "current0"): return 0
    case ("jdk/internal/access/SharedSecrets", "getJavaNioAccess"): return 0
    // Mapped persistent memory.
    case (unsafeOwner, "isWritebackEnabled"): return 0
    // The most buffers and bytes that one call can write.
    case ("sun/nio/ch/IOUtil", "iovMax"): return 1024
    case ("sun/nio/ch/IOUtil", "writevMax"): return Int(Int32.max)
    // IOStatus.UNSUPPORTED: transfer with a buffer.
    case ("sun/nio/ch/FileDispatcherImpl", "transferTo0"), ("sun/nio/ch/FileDispatcherImpl", "transferFrom0"):
        return -4
    // Advice to the kernel, and IOStatus.UNSUPPORTED: copy with a buffer.
    case ("sun/nio/fs/LinuxNativeDispatcher", "posix_fadvise"): return 0
    case ("sun/nio/fs/LinuxNativeDispatcher", "directCopy0"),
        ("sun/nio/fs/LinuxFileSystem", "directCopy0"), ("sun/nio/fs/BsdFileSystem", "directCopy0"): return -4
    default: return nil
    }
}

/// Classes behind parts of `java.nio.file` that abort if reached.
func isUnimplementedFileSystemClass(caller: String, name: String) -> Bool {
    // There is no security manager to ask for permission.
    if caller.hasPrefix("java/io/") { return name == "java/lang/RuntimePermission" }
    if caller == "java/net/URLConnection" { return name == "java/util/Date" }
    if caller == "jdk/internal/ref/Cleaner" {
        return name == "java/security/AccessController" || name == "jdk/internal/ref/Cleaner$1"
    }
    if caller == "java/time/Instant" { return name.hasPrefix("java/time/format/") }
    guard
        caller.hasPrefix("java/nio/file/") || caller.hasPrefix("sun/nio/fs/") || caller.hasPrefix("java/nio/channels/")
            || caller.hasPrefix("sun/nio/ch/")
    else { return false }
    return [
        "java/lang/SecurityManager", "java/lang/RuntimePermission", "java/security/AccessController",
        "java/util/ServiceLoader", "java/io/FilePermission", "sun/nio/ch/SocketInputStream",
        "sun/nio/ch/SocketOutputStream", "sun/nio/ch/SocketChannelImpl", "java/nio/channels/SelectableChannel",
        "sun/nio/ch/AsynchronousFileChannelImpl", "sun/nio/ch/IOVecWrapper",
        "jdk/internal/misc/TerminatingThreadLocal", "sun/nio/fs/LinuxFileStore", "sun/nio/fs/BsdFileStore",
        "sun/nio/fs/LinuxWatchService", "sun/nio/fs/PollingWatchService", "sun/nio/fs/LinuxDosFileAttributeView",
        "sun/nio/fs/LinuxUserDefinedFileAttributeView", "sun/nio/fs/BsdUserDefinedFileAttributeView",
        "sun/nio/fs/MimeTypesFileTypeDetector", "sun/nio/fs/UTIFileTypeDetector",
        "sun/nio/fs/UnixSecureDirectoryStream", "sun/nio/fs/MacOSXNativeDispatcher",
        // Privileged actions. `AccessController` is on this list, so nothing runs them.
        "sun/nio/ch/Util$3", "sun/nio/ch/Util$4", "java/nio/file/spi/FileSystemProvider$1",
    ].contains(name)
}

/// Natives for secure directory streams, extended attributes and mounted
/// file systems.
func isUnimplementedFileSystemCall(owner: String, name: String) -> Bool {
    switch owner {
    case unixNatives:
        return [
            "dup", "rewind", "getlinelen", "openat0", "unlinkat0", "renameat0", "fstatat0", "mknod0", "fdopendir",
            "fgetxattr0", "fsetxattr0", "fremovexattr0", "flistxattr",
        ].contains(name)
    case "sun/nio/ch/UnixFileDispatcherImpl":
        return ["readv0", "writev0", "allocationGranularity0", "map0", "unmap0", "setDirect0"].contains(name)
    // A copy on another thread, for `ExtendedCopyOption.INTERRUPTIBLE`.
    case "sun/nio/fs/Cancellable": return name == "runInterruptibly"
    // Only to split `Files.lines` between threads.
    case linesSpliterator: return name == "getMappedByteBuffer"
    case "sun/nio/fs/LinuxNativeDispatcher": return !["posix_fadvise", "directCopy0"].contains(name)
    case bsdNatives: return ["getfsstat", "fsstatEntry", "endfsstat", "getmntonname0"].contains(name)
    default: return false
    }
}

extension MethodEmitter {
    mutating func fieldAddress(_ key: String, of cls: String, in object: String, offset: Int) throws -> String {
        let layout = try instanceLayout(of: cls, hierarchy: context.hierarchy, context: methodContext)
        guard let slot = layout.fields[key] else {
            throw fail("internal error: no field \(cls).\(key)", at: offset)
        }
        let address = fresh("%fdf")
        emit("  \(address) = getelementptr i8, ptr \(object), i64 \(slot.byteOffset)")
        return address
    }

    /// What a file system function takes in place of an object: the path of a
    /// `File`, a field of a `FileDescriptor` and the address in a
    /// `NativeBuffer`. Nil for an argument that
    /// it does not take.
    mutating func fileSystemArgument(
        _ value: String, type: JvmType, owner: String, name: String, offset: Int
    ) throws -> String? {
        if type == .object(fileClass), owner == "java/io/UnixFileSystem" {
            let address = try fieldAddress("path:Ljava/lang/String;", of: fileClass, in: value, offset: offset)
            let path = fresh("%fpt")
            emit("  \(path) = load ptr, ptr \(address)")
            return path
        }
        if type == .object("java/io/FileDescriptor"),
            owner.hasPrefix("sun/nio/ch/") || owner == fileDescriptorAccess
        {
            let field = name.hasSuffix("Append") ? "append:Z" : "fd:I"
            return try fieldAddress(field, of: "java/io/FileDescriptor", in: value, offset: offset)
        }
        if type == .object("java/nio/Buffer"), owner == javaNioAccess {
            return try fieldAddress("address:J", of: "java/nio/Buffer", in: value, offset: offset)
        }
        if type == .object(storeAttributes) {
            return try fieldAddress("f_frsize:J", of: storeAttributes, in: value, offset: offset)
        }
        if type == .object(nativeBuffer) {
            return try fieldAddress("address:J", of: nativeBuffer, in: value, offset: offset)
        }
        return type == .object(fileAttributes) ? nil : value
    }

    /// Copies what `stat` found into the object the native method fills.
    mutating func emitFileAttributes(into object: String, offset: Int) throws {
        let fields = [
            "st_mode:I", "st_ino:J", "st_dev:J", "st_rdev:J", "st_nlink:I", "st_uid:I", "st_gid:I", "st_size:J",
            "st_atime_sec:J", "st_atime_nsec:J", "st_mtime_sec:J", "st_mtime_nsec:J", "st_ctime_sec:J",
            "st_ctime_nsec:J", "st_birthtime_sec:J", "st_birthtime_nsec:J",
        ]
        let found = fresh("%sta")
        declares.insert("declare ptr @spacebound_nio_attributes()")
        emit("  \(found) = call ptr @spacebound_nio_attributes()")
        for (index, field) in fields.enumerated() {
            let address = try fieldAddress(field, of: fileAttributes, in: object, offset: offset)
            let source = fresh("%sts")
            let value = fresh("%stv")
            emit("  \(source) = getelementptr i64, ptr \(found), i64 \(index)")
            emit("  \(value) = load i64, ptr \(source)")
            if field.hasSuffix(":I") {
                let narrow = fresh("%stn")
                emit("  \(narrow) = trunc i64 \(value) to i32")
                emit("  store i32 \(narrow), ptr \(address)")
            } else {
                emit("  store i64 \(value), ptr \(address)")
            }
        }
    }

    /// Throws `new UnixException(errno)` if the last native call failed.
    mutating func emitUnixExceptionCheck(offset: Int) throws {
        let error = fresh("%nioe")
        let failed = fresh("%niof")
        let thrown = fresh("%NioThrow")
        let done = fresh("%NioDone")
        declares.insert("declare i32 @spacebound_nio_error()")
        emit("  \(error) = call i32 @spacebound_nio_error()")
        emit("  \(failed) = icmp ne i32 \(error), 0")
        emit("  br i1 \(failed), label \(thrown), label \(done)")
        emit("\(thrown.dropFirst()):")
        let layout = try instanceLayout(of: unixException, hierarchy: context.hierarchy, context: methodContext)
        let meta = mangleClassMeta(className: unixException)
        fieldGlobals[meta] = "@\(meta) = external global %spacebound_class_t"
        let initializer = mangleMethod(className: unixException, name: "<init>", descriptor: "(I)V")
        declares.insert(llvmDeclare(mangled: initializer, returns: nil, params: [.int], isStatic: false))
        let exception = fresh("%niox")
        emit("  \(exception) = call ptr @spacebound_alloc(i64 \(layout.size))")
        emit("  store ptr @\(meta), ptr \(exception)")
        emit("  call void @\(initializer)(ptr \(exception), i32 \(error))")
        emit("  call ptr @spacebound_throw_obj(ptr \(exception))")
        emit("  br label \(done)")
        emit("\(done.dropFirst()):")
    }
}

/// Native methods declared to throw `UnixException`.
func throwsUnixException(owner: String, name: String) -> Bool {
    owner == bsdNatives || owner == "sun/nio/fs/UnixFileSystem"
        || owner == unixNatives && !["stat0", "access0", "strerror", "init"].contains(name)
}

func fillsFileAttributes(owner: String, descriptor: String) -> Bool {
    owner == unixNatives && descriptor.contains("L\(fileAttributes);")
}
