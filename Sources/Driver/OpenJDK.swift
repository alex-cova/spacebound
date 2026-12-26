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
    "java/beans/ConstructorProperties",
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

/// The same for `java.xml`. Nothing here parses XML.
let onDemandXMLClasses: Set<String> = [
    "org/xml/sax/InputSource",
    "org/xml/sax/SAXException",
    "org/xml/sax/SAXParseException",
]

/// The same, in the module `java.naming`.
let onDemandNamingClasses: Set<String> = [
    "javax/naming/NameNotFoundException",
    "javax/naming/NamingException",
]

/// Outer names of OpenJDK classes that a default build loads, with their
/// nested classes, when reachable code first names one. Unlike the slice
/// above they cost nothing in a program that does not use them.
let onDemandJDKClasses: Set<String> = [
    "java/lang/CharSequence$1CharIterator",
    "java/lang/CharSequence$1CodePointIterator",
    "java/lang/Math$RandomNumberGeneratorHolder",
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
    "java/io/DefaultFileSystem",
    "java/io/DeleteOnExitHook",
    "java/io/EOFException",
    "java/io/File",
    "java/io/File$PathStatus",
    "java/io/File$TempDirectory",
    "java/io/FileCleanable",
    "java/io/FileDescriptor",
    "java/io/FileFilter",
    "java/io/FileInputStream",
    "java/io/FileNotFoundException",
    "java/io/FileOutputStream",
    "java/io/FileReader",
    "java/io/FileSystem",
    "java/io/FileWriter",
    "java/io/FilenameFilter",
    "java/io/FilterInputStream",
    "java/io/FilterOutputStream",
    "java/io/Flushable",
    "java/io/InputStream",
    "java/io/InputStreamReader",
    "java/io/InvalidObjectException",
    "java/io/ObjectStreamException",
    "java/io/OutputStream",
    "java/io/OutputStreamWriter",
    "java/io/PrintStream",
    "java/io/PrintWriter",
    "java/io/PushbackInputStream",
    "java/io/Reader",
    "java/io/SequenceInputStream",
    "java/io/StreamCorruptedException",
    "java/io/StringReader",
    "java/io/StringWriter",
    "java/io/SyncFailedException",
    "java/io/UTFDataFormatException",
    "java/io/UncheckedIOException",
    "java/io/UnixFileSystem",
    "java/io/Writer",
    "java/lang/AbstractMethodError",
    "java/lang/CharacterData",
    "java/lang/CharacterData00",
    "java/lang/CharacterData01",
    "java/lang/CharacterData02",
    "java/lang/CharacterData03",
    "java/lang/CharacterData0E",
    "java/lang/CharacterDataLatin1",
    "java/lang/CharacterDataPrivateUse",
    "java/lang/CharacterDataUndefined",
    "java/lang/ClassCircularityError",
    "java/lang/ClassLoader",
    "java/lang/ClassNotFoundException",
    "java/lang/ClassFormatError",
    "java/lang/CloneNotSupportedException",
    "java/lang/CompoundEnumeration",
    "java/lang/Deprecated",
    "java/lang/FdLibm",
    "java/lang/FunctionalInterface",
    "java/lang/IllegalAccessError",
    "java/lang/IllegalAccessException",
    "java/lang/IllegalCallerException",
    "java/lang/IllegalMonitorStateException",
    "java/lang/IllegalThreadStateException",
    "java/lang/IncompatibleClassChangeError",
    "java/lang/InstantiationError",
    "java/lang/LinkageError",
    "java/lang/NoClassDefFoundError",
    "java/lang/NoSuchFieldError",
    "java/lang/NoSuchFieldException",
    "java/lang/NoSuchMethodError",
    "java/lang/Number",
    "java/lang/SafeVarargs",
    "java/lang/SecurityException",
    "java/lang/ThreadLocal",
    "java/lang/TypeNotPresentException",
    "java/lang/UnsatisfiedLinkError",
    "java/lang/VerifyError",
    "java/lang/annotation/Annotation",
    "java/lang/annotation/AnnotationFormatError",
    "java/lang/annotation/Documented",
    "java/lang/annotation/ElementType",
    "java/lang/annotation/Inherited",
    "java/lang/annotation/Repeatable",
    "java/lang/annotation/Retention",
    "java/lang/annotation/RetentionPolicy",
    "java/lang/annotation/Target",
    "java/lang/constant/Constable",
    "java/lang/constant/ConstantDesc",
    "java/lang/invoke/SerializedLambda",
    "java/lang/invoke/TypeDescriptor",
    "java/lang/invoke/TypeDescriptor$OfField",
    "java/lang/ref/FinalReference",
    "java/lang/ref/PhantomReference",
    "java/lang/ref/ReferenceQueue",
    "java/lang/ref/SoftReference",
    "java/lang/ref/WeakReference",
    "java/lang/reflect/AnnotatedElement",
    "java/lang/reflect/GenericArrayType",
    "java/lang/reflect/GenericDeclaration",
    "java/lang/reflect/GenericSignatureFormatError",
    "java/lang/reflect/InvocationHandler",
    "java/lang/reflect/MalformedParameterizedTypeException",
    "java/lang/reflect/Member",
    "java/lang/reflect/Modifier",
    "java/lang/reflect/ParameterizedType",
    "java/lang/reflect/TypeVariable",
    "java/lang/reflect/UndeclaredThrowableException",
    "java/lang/reflect/WildcardType",
    "java/math/BigDecimal",
    "java/math/BigDecimal$1",
    "java/math/BigDecimal$LongOverflow",
    "java/math/BigDecimal$StringBuilderHelper",
    "java/math/BigDecimal$UnsafeHolder",
    "java/math/BigInteger",
    "java/math/BigInteger$RecursiveOp",
    "java/math/BigInteger$RecursiveOp$RecursiveMultiply",
    "java/math/BigInteger$RecursiveOp$RecursiveSquare",
    "java/math/BigInteger$UnsafeHolder",
    "java/math/BitSieve",
    "java/math/MathContext",
    "java/math/MutableBigInteger",
    "java/math/RoundingMode",
    "java/math/SignedMutableBigInteger",
    "java/net/Authenticator",
    "java/net/BindException",
    "java/net/CacheRequest",
    "java/net/CacheResponse",
    "java/net/ConnectException",
    "java/net/CookieHandler",
    "java/net/DelegatingSocketImpl",
    "java/net/FileNameMap",
    "java/net/HttpConnectSocketImpl",
    "java/net/HttpRetryException",
    "java/net/HttpURLConnection",
    "java/net/IDN",
    "java/net/Inet4Address",
    "java/net/Inet4AddressImpl",
    "java/net/Inet6Address",
    "java/net/Inet6AddressImpl",
    "java/net/InetAddress",
    "java/net/InetAddressImpl",
    "java/net/InetSocketAddress",
    "java/net/InterfaceAddress",
    "java/net/MalformedURLException",
    "java/net/NetworkInterface",
    "java/net/NoRouteToHostException",
    "java/net/PasswordAuthentication",
    "java/net/PortUnreachableException",
    "java/net/ProtocolException",
    "java/net/ProtocolFamily",
    "java/net/Proxy",
    "java/net/ProxySelector",
    "java/net/ResponseCache",
    "java/net/SecureCacheResponse",
    "java/net/ServerSocket",
    "java/net/Socket",
    "java/net/SocketAddress",
    "java/net/SocketException",
    "java/net/SocketImpl",
    "java/net/SocketImplFactory",
    "java/net/SocketOption",
    "java/net/SocketOptions",
    "java/net/SocksConsts",
    "java/net/SocksSocketImpl",
    "java/net/StandardProtocolFamily",
    "java/net/StandardSocketOptions",
    "java/net/URI",
    "java/net/URISyntaxException",
    "java/net/URL",
    "java/net/URLClassLoader",
    "java/net/URLConnection",
    "java/net/URLConnection$1",
    "java/net/URLDecoder",
    "java/net/URLStreamHandler",
    "java/net/URLStreamHandlerFactory",
    "java/net/UnknownHostException",
    "java/net/UnknownServiceException",
    "java/net/spi/InetAddressResolver",
    "java/net/spi/InetAddressResolverProvider",
    "java/nio/Bits",
    "java/nio/Bits$1",
    "java/nio/Buffer",
    "java/nio/BufferMismatch",
    "java/nio/BufferOverflowException",
    "java/nio/BufferUnderflowException",
    "java/nio/ByteBuffer",
    "java/nio/ByteOrder",
    "java/nio/CharBuffer",
    "java/nio/CharBufferSpliterator",
    "java/nio/DirectByteBuffer",
    "java/nio/DirectByteBuffer$Deallocator",
    "java/nio/DirectByteBufferR",
    "java/nio/HeapByteBuffer",
    "java/nio/HeapByteBufferR",
    "java/nio/HeapCharBuffer",
    "java/nio/HeapCharBufferR",
    "java/nio/InvalidMarkException",
    "java/nio/MappedByteBuffer",
    "java/nio/MappedByteBuffer$1",
    "java/nio/ReadOnlyBufferException",
    "java/nio/StringCharBuffer",
    "java/nio/channels/AcceptPendingException",
    "java/nio/channels/AlreadyBoundException",
    "java/nio/channels/AlreadyConnectedException",
    "java/nio/channels/ByteChannel",
    "java/nio/channels/CancelledKeyException",
    "java/nio/channels/Channel",
    "java/nio/channels/Channels",
    "java/nio/channels/Channels$1",
    "java/nio/channels/Channels$2",
    "java/nio/channels/Channels$ReadableByteChannelImpl",
    "java/nio/channels/Channels$WritableByteChannelImpl",
    "java/nio/channels/ClosedByInterruptException",
    "java/nio/channels/ClosedChannelException",
    "java/nio/channels/CompletionHandler",
    "java/nio/channels/ConnectionPendingException",
    "java/nio/channels/FileChannel",
    "java/nio/channels/FileChannel$MapMode",
    "java/nio/channels/FileLock",
    "java/nio/channels/FileLockInterruptionException",
    "java/nio/channels/GatheringByteChannel",
    "java/nio/channels/IllegalBlockingModeException",
    "java/nio/channels/IllegalChannelGroupException",
    "java/nio/channels/InterruptedByTimeoutException",
    "java/nio/channels/InterruptibleChannel",
    "java/nio/channels/MembershipKey",
    "java/nio/channels/MulticastChannel",
    "java/nio/channels/NetworkChannel",
    "java/nio/channels/NoConnectionPendingException",
    "java/nio/channels/NonReadableChannelException",
    "java/nio/channels/NonWritableChannelException",
    "java/nio/channels/NotYetBoundException",
    "java/nio/channels/NotYetConnectedException",
    "java/nio/channels/OverlappingFileLockException",
    "java/nio/channels/ReadPendingException",
    "java/nio/channels/ReadableByteChannel",
    "java/nio/channels/ScatteringByteChannel",
    "java/nio/channels/SeekableByteChannel",
    "java/nio/channels/ShutdownChannelGroupException",
    "java/nio/channels/UnresolvedAddressException",
    "java/nio/channels/UnsupportedAddressTypeException",
    "java/nio/channels/WritableByteChannel",
    "java/nio/channels/WritePendingException",
    "java/nio/channels/spi/AbstractInterruptibleChannel",
    "java/nio/channels/spi/AbstractInterruptibleChannel$1",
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
    "java/nio/file/AccessDeniedException",
    "java/nio/file/AccessMode",
    "java/nio/file/AtomicMoveNotSupportedException",
    "java/nio/file/ClosedDirectoryStreamException",
    "java/nio/file/ClosedFileSystemException",
    "java/nio/file/ClosedWatchServiceException",
    "java/nio/file/CopyMoveHelper",
    "java/nio/file/CopyMoveHelper$CopyOptions",
    "java/nio/file/CopyOption",
    "java/nio/file/DirectoryIteratorException",
    "java/nio/file/DirectoryNotEmptyException",
    "java/nio/file/DirectoryStream",
    "java/nio/file/DirectoryStream$Filter",
    "java/nio/file/FileAlreadyExistsException",
    "java/nio/file/FileChannelLinesSpliterator",
    "java/nio/file/FileChannelLinesSpliterator$1",
    "java/nio/file/FileStore",
    "java/nio/file/FileSystem",
    "java/nio/file/FileSystemAlreadyExistsException",
    "java/nio/file/FileSystemException",
    "java/nio/file/FileSystemLoopException",
    "java/nio/file/FileSystemNotFoundException",
    "java/nio/file/FileSystems",
    "java/nio/file/FileSystems$DefaultFileSystemHolder",
    "java/nio/file/FileSystems$DefaultFileSystemHolder$1",
    "java/nio/file/FileTreeIterator",
    "java/nio/file/FileTreeWalker",
    "java/nio/file/FileTreeWalker$1",
    "java/nio/file/FileTreeWalker$DirectoryNode",
    "java/nio/file/FileTreeWalker$Event",
    "java/nio/file/FileTreeWalker$EventType",
    "java/nio/file/FileVisitOption",
    "java/nio/file/FileVisitResult",
    "java/nio/file/FileVisitor",
    "java/nio/file/Files",
    "java/nio/file/Files$1",
    "java/nio/file/Files$2",
    "java/nio/file/Files$3",
    "java/nio/file/Files$AcceptAllFilter",
    "java/nio/file/Files$FileTypeDetectors",
    "java/nio/file/Files$FileTypeDetectors$1",
    "java/nio/file/Files$FileTypeDetectors$2",
    "java/nio/file/InvalidPathException",
    "java/nio/file/LinkOption",
    "java/nio/file/LinkPermission",
    "java/nio/file/NoSuchFileException",
    "java/nio/file/NotDirectoryException",
    "java/nio/file/NotLinkException",
    "java/nio/file/OpenOption",
    "java/nio/file/Path",
    "java/nio/file/Path$1",
    "java/nio/file/PathMatcher",
    "java/nio/file/Paths",
    "java/nio/file/ProviderMismatchException",
    "java/nio/file/ProviderNotFoundException",
    "java/nio/file/ReadOnlyFileSystemException",
    "java/nio/file/SecureDirectoryStream",
    "java/nio/file/SimpleFileVisitor",
    "java/nio/file/StandardCopyOption",
    "java/nio/file/StandardOpenOption",
    "java/nio/file/StandardWatchEventKinds",
    "java/nio/file/StandardWatchEventKinds$StdWatchEventKind",
    "java/nio/file/TempFileHelper",
    "java/nio/file/TempFileHelper$PosixPermissions",
    "java/nio/file/WatchEvent",
    "java/nio/file/WatchEvent$Kind",
    "java/nio/file/WatchEvent$Modifier",
    "java/nio/file/WatchKey",
    "java/nio/file/WatchService",
    "java/nio/file/Watchable",
    "java/nio/file/attribute/AclEntry",
    "java/nio/file/attribute/AclEntry$Builder",
    "java/nio/file/attribute/AclEntryFlag",
    "java/nio/file/attribute/AclEntryPermission",
    "java/nio/file/attribute/AclEntryType",
    "java/nio/file/attribute/AclFileAttributeView",
    "java/nio/file/attribute/AttributeView",
    "java/nio/file/attribute/BasicFileAttributeView",
    "java/nio/file/attribute/BasicFileAttributes",
    "java/nio/file/attribute/DosFileAttributeView",
    "java/nio/file/attribute/DosFileAttributes",
    "java/nio/file/attribute/FileAttribute",
    "java/nio/file/attribute/FileAttributeView",
    "java/nio/file/attribute/FileOwnerAttributeView",
    "java/nio/file/attribute/FileStoreAttributeView",
    "java/nio/file/attribute/FileTime",
    "java/nio/file/attribute/FileTime$1",
    "java/nio/file/attribute/GroupPrincipal",
    "java/nio/file/attribute/PosixFileAttributeView",
    "java/nio/file/attribute/PosixFileAttributes",
    "java/nio/file/attribute/PosixFilePermission",
    "java/nio/file/attribute/PosixFilePermissions",
    "java/nio/file/attribute/PosixFilePermissions$1",
    "java/nio/file/attribute/UserDefinedFileAttributeView",
    "java/nio/file/attribute/UserPrincipal",
    "java/nio/file/attribute/UserPrincipalLookupService",
    "java/nio/file/attribute/UserPrincipalNotFoundException",
    "java/nio/file/spi/FileSystemProvider",
    "java/nio/file/spi/FileTypeDetector",
    "java/security/AlgorithmParameters",
    "java/security/AlgorithmParametersSpi",
    "java/security/CodeSource",
    "java/security/GeneralSecurityException",
    "java/security/InvalidKeyException",
    "java/security/Key",
    "java/security/KeyException",
    "java/security/KeyFactory",
    "java/security/KeyFactorySpi",
    "java/security/KeyManagementException",
    "java/security/NoSuchAlgorithmException",
    "java/security/NoSuchProviderException",
    "java/security/PrivilegedActionException",
    "java/security/ProtectionDomain",
    "java/security/PublicKey",
    "java/security/SecureClassLoader",
    "java/security/cert/CertStoreParameters",
    "java/security/cert/Certificate",
    "java/security/cert/CertificateEncodingException",
    "java/security/cert/CertificateException",
    "java/security/cert/CertificateExpiredException",
    "java/security/cert/CertificateNotYetValidException",
    "java/security/cert/CertificateParsingException",
    "java/security/cert/Extension",
    "java/security/cert/PolicyQualifierInfo",
    "java/security/cert/X509Certificate",
    "java/security/cert/X509Extension",
    "java/security/spec/EncodedKeySpec",
    "java/security/spec/InvalidKeySpecException",
    "java/security/spec/InvalidParameterSpecException",
    "java/security/spec/X509EncodedKeySpec",
    "java/text/AttributeEntry",
    "java/text/AttributedCharacterIterator",
    "java/text/AttributedString",
    "java/text/CharacterIterator",
    "java/text/CharacterIteratorFieldDelegate",
    "java/text/ChoiceFormat",
    "java/text/DecimalFormat",
    "java/text/DecimalFormatSymbols",
    "java/text/DigitList",
    "java/text/DontCareFieldPosition",
    "java/text/FieldPosition",
    "java/text/Format",
    "java/text/MessageFormat",
    "java/text/NumberFormat",
    "java/text/ParseException",
    "java/text/ParsePosition",
    "java/text/StringCharacterIterator",
    "java/text/spi/DecimalFormatSymbolsProvider",
    "java/text/spi/NumberFormatProvider",
    "java/time/Clock",
    "java/time/Clock$FixedClock",
    "java/time/Clock$OffsetClock",
    "java/time/Clock$SourceClock",
    "java/time/Clock$SystemClock",
    "java/time/Clock$SystemInstantSource",
    "java/time/Clock$TickClock",
    "java/time/DateTimeException",
    "java/time/DayOfWeek",
    "java/time/Duration",
    "java/time/Duration$1",
    "java/time/Duration$DurationUnits",
    "java/time/Duration$Lazy",
    "java/time/Instant",
    "java/time/Instant$1",
    "java/time/InstantSource",
    "java/time/LocalDate",
    "java/time/LocalDate$1",
    "java/time/LocalDateTime",
    "java/time/LocalDateTime$1",
    "java/time/LocalTime",
    "java/time/LocalTime$1",
    "java/time/Month",
    "java/time/MonthDay",
    "java/time/MonthDay$1",
    "java/time/OffsetDateTime",
    "java/time/OffsetDateTime$1",
    "java/time/OffsetTime",
    "java/time/OffsetTime$1",
    "java/time/Period",
    "java/time/Ser",
    "java/time/Year",
    "java/time/Year$1",
    "java/time/YearMonth",
    "java/time/YearMonth$1",
    "java/time/ZoneId",
    "java/time/ZoneId$1",
    "java/time/ZoneOffset",
    "java/time/ZoneRegion",
    "java/time/ZonedDateTime",
    "java/time/ZonedDateTime$1",
    "java/time/chrono/AbstractChronology",
    "java/time/chrono/ChronoLocalDate",
    "java/time/chrono/ChronoLocalDateImpl",
    "java/time/chrono/ChronoLocalDateImpl$1",
    "java/time/chrono/ChronoLocalDateTime",
    "java/time/chrono/ChronoLocalDateTimeImpl",
    "java/time/chrono/ChronoLocalDateTimeImpl$1",
    "java/time/chrono/ChronoPeriod",
    "java/time/chrono/ChronoPeriodImpl",
    "java/time/chrono/ChronoZonedDateTime",
    "java/time/chrono/ChronoZonedDateTime$1",
    "java/time/chrono/ChronoZonedDateTimeImpl",
    "java/time/chrono/ChronoZonedDateTimeImpl$1",
    "java/time/chrono/Chronology",
    "java/time/chrono/Chronology$1",
    "java/time/chrono/Era",
    "java/time/chrono/HijrahChronology",
    "java/time/chrono/HijrahChronology$1",
    "java/time/chrono/HijrahDate",
    "java/time/chrono/HijrahDate$1",
    "java/time/chrono/HijrahEra",
    "java/time/chrono/IsoChronology",
    "java/time/chrono/IsoEra",
    "java/time/chrono/JapaneseChronology",
    "java/time/chrono/JapaneseChronology$1",
    "java/time/chrono/JapaneseDate",
    "java/time/chrono/JapaneseDate$1",
    "java/time/chrono/JapaneseEra",
    "java/time/chrono/MinguoChronology",
    "java/time/chrono/MinguoChronology$1",
    "java/time/chrono/MinguoDate",
    "java/time/chrono/MinguoDate$1",
    "java/time/chrono/MinguoEra",
    "java/time/chrono/Ser",
    "java/time/chrono/ThaiBuddhistChronology",
    "java/time/chrono/ThaiBuddhistChronology$1",
    "java/time/chrono/ThaiBuddhistDate",
    "java/time/chrono/ThaiBuddhistDate$1",
    "java/time/chrono/ThaiBuddhistEra",
    "java/time/format/DateTimeParseException",
    "java/time/temporal/ChronoField",
    "java/time/temporal/ChronoUnit",
    "java/time/temporal/IsoFields",
    "java/time/temporal/IsoFields$Field",
    "java/time/temporal/IsoFields$Field$1",
    "java/time/temporal/IsoFields$Field$2",
    "java/time/temporal/IsoFields$Field$3",
    "java/time/temporal/IsoFields$Field$4",
    "java/time/temporal/IsoFields$Unit",
    "java/time/temporal/JulianFields",
    "java/time/temporal/JulianFields$Field",
    "java/time/temporal/Temporal",
    "java/time/temporal/TemporalAccessor",
    "java/time/temporal/TemporalAdjuster",
    "java/time/temporal/TemporalAdjusters",
    "java/time/temporal/TemporalAmount",
    "java/time/temporal/TemporalField",
    "java/time/temporal/TemporalQueries",
    "java/time/temporal/TemporalQueries$1",
    "java/time/temporal/TemporalQueries$2",
    "java/time/temporal/TemporalQueries$3",
    "java/time/temporal/TemporalQueries$4",
    "java/time/temporal/TemporalQueries$5",
    "java/time/temporal/TemporalQueries$6",
    "java/time/temporal/TemporalQueries$7",
    "java/time/temporal/TemporalQuery",
    "java/time/temporal/TemporalUnit",
    "java/time/temporal/UnsupportedTemporalTypeException",
    "java/time/temporal/ValueRange",
    "java/time/temporal/WeekFields",
    "java/time/temporal/WeekFields$ComputedDayOfField",
    "java/time/zone/Ser",
    "java/time/zone/TzdbZoneRulesProvider",
    "java/time/zone/ZoneOffsetTransition",
    "java/time/zone/ZoneOffsetTransitionRule",
    "java/time/zone/ZoneOffsetTransitionRule$TimeDefinition",
    "java/time/zone/ZoneRules",
    "java/time/zone/ZoneRulesException",
    "java/time/zone/ZoneRulesProvider",
    "java/time/zone/ZoneRulesProvider$1",
    "java/util/AbstractList",
    "java/util/AbstractMap",
    "java/util/AbstractQueue",
    "java/util/AbstractSequentialList",
    "java/util/ArrayDeque",
    "java/util/ArrayList",
    "java/util/Arrays",
    "java/util/Base64",
    "java/util/BitSet",
    "java/util/Calendar",
    "java/util/Collections",
    "java/util/ComparableTimSort",
    "java/util/Comparator",
    "java/util/Comparators",
    "java/util/Currency",
    "java/util/Date",
    "java/util/Deque",
    "java/util/Dictionary",
    "java/util/DoubleSummaryStatistics",
    "java/util/DualPivotQuicksort",
    "java/util/DuplicateFormatFlagsException",
    "java/util/EmptyStackException",
    "java/util/EnumMap",
    "java/util/EnumMap$1",
    "java/util/EnumMap$EntryIterator",
    "java/util/EnumMap$EntryIterator$Entry",
    "java/util/EnumMap$EntrySet",
    "java/util/EnumMap$EnumMapIterator",
    "java/util/EnumMap$KeyIterator",
    "java/util/EnumMap$KeySet",
    "java/util/EnumMap$ValueIterator",
    "java/util/EnumMap$Values",
    "java/util/EnumSet",
    "java/util/Enumeration",
    "java/util/EventListener",
    "java/util/EventObject",
    "java/util/FormatFlagsConversionMismatchException",
    "java/util/Formattable",
    "java/util/FormattableFlags",
    "java/util/Formatter",
    "java/util/FormatterClosedException",
    "java/util/GregorianCalendar",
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
    "java/util/InputMismatchException",
    "java/util/IntSummaryStatistics",
    "java/util/InvalidPropertiesFormatException",
    "java/util/JumboEnumSet",
    "java/util/JumboEnumSet$EnumSetIterator",
    "java/util/LinkedHashMap",
    "java/util/LinkedHashSet",
    "java/util/LinkedList",
    "java/util/LongSummaryStatistics",
    "java/util/Map",
    "java/util/Map$Entry",
    "java/util/MissingFormatArgumentException",
    "java/util/MissingFormatWidthException",
    "java/util/NavigableMap",
    "java/util/NavigableSet",
    "java/util/OptionalDouble",
    "java/util/OptionalInt",
    "java/util/OptionalLong",
    "java/util/PrimitiveIterator",
    "java/util/PriorityQueue",
    "java/util/Properties",
    "java/util/Queue",
    "java/util/Random",
    "java/util/RegularEnumSet",
    "java/util/RegularEnumSet$EnumSetIterator",
    "java/util/ReverseOrderDequeView",
    "java/util/ReverseOrderListView",
    "java/util/ReverseOrderSortedMapView",
    "java/util/ReverseOrderSortedSetView",
    "java/util/Scanner",
    "java/util/SequencedMap",
    "java/util/SimpleTimeZone",
    "java/util/SortedMap",
    "java/util/SortedSet",
    "java/util/Spliterator",
    "java/util/Spliterators",
    "java/util/SplittableRandom",
    "java/util/Stack",
    "java/util/StringJoiner",
    "java/util/StringTokenizer",
    "java/util/TimSort",
    "java/util/TimeZone",
    "java/util/TreeMap",
    "java/util/TreeSet",
    "java/util/ServiceConfigurationError",
    "java/util/ServiceLoader",
    "java/util/UUID",
    "java/util/UnknownFormatConversionException",
    "java/util/UnknownFormatFlagsException",
    "java/util/Vector",
    "java/util/WeakHashMap",
    "java/util/concurrent/AbstractExecutorService",
    "java/util/concurrent/BlockingQueue",
    "java/util/concurrent/BrokenBarrierException",
    "java/util/concurrent/Callable",
    "java/util/concurrent/CancellationException",
    "java/util/concurrent/CompletableFuture",
    "java/util/concurrent/CompletionException",
    "java/util/concurrent/CompletionStage",
    "java/util/concurrent/ConcurrentLinkedDeque",
    "java/util/concurrent/ConcurrentLinkedQueue",
    "java/util/concurrent/ConcurrentSkipListMap",
    "java/util/concurrent/ConcurrentSkipListSet",
    "java/util/concurrent/CyclicBarrier",
    "java/util/concurrent/ExecutorService",
    "java/util/concurrent/CountedCompleter",
    "java/util/concurrent/ForkJoinPool",
    "java/util/concurrent/ForkJoinWorkerThread",
    "java/util/ArrayPrefixHelpers",
    "java/util/ArraysParallelSortHelpers",
    "java/util/concurrent/ThreadLocalRandom",
    "java/util/concurrent/atomic/LongAdder",
    "java/util/concurrent/atomic/Striped64",
    "java/util/function/BiPredicate",
    "java/util/concurrent/Phaser",
    "java/util/concurrent/RecursiveAction",
    "java/util/concurrent/SubmissionPublisher",
    "java/util/concurrent/RejectedExecutionException",
    "java/util/concurrent/RunnableScheduledFuture",
    "java/util/concurrent/Future",
    "java/util/concurrent/FutureTask",
    "java/util/concurrent/RunnableFuture",
    "java/util/concurrent/ScheduledFuture",
    "java/util/concurrent/atomic/AtomicBoolean",
    "java/util/concurrent/atomic/AtomicInteger",
    "java/util/concurrent/atomic/AtomicIntegerArray",
    "java/util/concurrent/atomic/AtomicLong",
    "java/util/concurrent/atomic/AtomicLongArray",
    "java/util/concurrent/atomic/AtomicReference",
    "java/util/concurrent/atomic/AtomicReferenceArray",
    "java/lang/Thread$State",
    "java/lang/Thread$UncaughtExceptionHandler",
    "java/util/concurrent/ConcurrentHashMap",
    "java/util/concurrent/ConcurrentMap",
    "java/util/concurrent/CopyOnWriteArrayList",
    "java/util/concurrent/CopyOnWriteArraySet",
    "java/util/concurrent/CountDownLatch",
    "java/util/concurrent/ExecutionException",
    "java/util/concurrent/Executor",
    "java/util/concurrent/Executors",
    "java/util/concurrent/Flow",
    "java/util/concurrent/ForkJoinTask",
    "java/util/concurrent/Helpers",
    "java/util/concurrent/RecursiveTask",
    "java/util/concurrent/TimeUnit",
    "java/util/concurrent/TimeoutException",
    "java/util/concurrent/locks/AbstractOwnableSynchronizer",
    "java/util/concurrent/locks/AbstractQueuedSynchronizer",
    "java/util/concurrent/locks/Condition",
    "java/util/concurrent/locks/Lock",
    "java/util/concurrent/locks/LockSupport",
    "java/util/concurrent/locks/ReadWriteLock",
    "java/util/concurrent/locks/ReentrantLock",
    "java/util/concurrent/locks/ReentrantReadWriteLock",
    "java/util/concurrent/locks/ReentrantReadWriteLock$FairSync",
    "java/util/concurrent/locks/ReentrantReadWriteLock$NonfairSync",
    "java/util/concurrent/locks/ReentrantReadWriteLock$ReadLock",
    "java/util/concurrent/locks/ReentrantReadWriteLock$Sync",
    "java/util/concurrent/locks/ReentrantReadWriteLock$Sync$HoldCounter",
    "java/util/concurrent/locks/ReentrantReadWriteLock$Sync$ThreadLocalHoldCounter",
    "java/util/concurrent/locks/ReentrantReadWriteLock$WriteLock",
    "java/util/function/BiConsumer",
    "java/util/function/BiFunction",
    "java/util/function/BinaryOperator",
    "java/util/function/BooleanSupplier",
    "java/util/function/Consumer",
    "java/util/function/DoubleBinaryOperator",
    "java/util/function/DoubleConsumer",
    "java/util/function/DoubleFunction",
    "java/util/function/DoublePredicate",
    "java/util/function/DoubleSupplier",
    "java/util/function/DoubleToIntFunction",
    "java/util/function/DoubleToLongFunction",
    "java/util/function/DoubleUnaryOperator",
    "java/util/function/Function",
    "java/util/function/IntBinaryOperator",
    "java/util/function/IntConsumer",
    "java/util/function/IntFunction",
    "java/util/function/IntPredicate",
    "java/util/function/IntSupplier",
    "java/util/function/IntToDoubleFunction",
    "java/util/function/IntToLongFunction",
    "java/util/function/IntUnaryOperator",
    "java/util/function/LongBinaryOperator",
    "java/util/function/LongConsumer",
    "java/util/function/LongFunction",
    "java/util/function/LongPredicate",
    "java/util/function/LongSupplier",
    "java/util/function/LongToDoubleFunction",
    "java/util/function/LongToIntFunction",
    "java/util/function/LongUnaryOperator",
    "java/util/function/ObjDoubleConsumer",
    "java/util/function/ObjIntConsumer",
    "java/util/function/ObjLongConsumer",
    "java/util/function/Predicate",
    "java/util/function/ToDoubleBiFunction",
    "java/util/function/ToDoubleFunction",
    "java/util/function/ToIntBiFunction",
    "java/util/function/ToIntFunction",
    "java/util/function/ToLongBiFunction",
    "java/util/function/ToLongFunction",
    "java/util/function/UnaryOperator",
    "java/util/random/RandomGenerator",
    "java/util/regex/MatchResult",
    "java/util/regex/MatchSnapshot",
    "java/util/spi/LocaleServiceProvider",
    "java/util/zip/CRC32",
    "java/util/zip/Checksum",
    "javax/net/SocketFactory",
    "javax/net/ssl/ExtendedSSLSession",
    "javax/net/ssl/HandshakeCompletedEvent",
    "javax/net/ssl/HandshakeCompletedListener",
    "javax/net/ssl/HostnameVerifier",
    "javax/net/ssl/HttpsURLConnection",
    "javax/net/ssl/KeyManager",
    "javax/net/ssl/SNIHostName",
    "javax/net/ssl/SNIServerName",
    "javax/net/ssl/SSLContext",
    "javax/net/ssl/SSLContextSpi",
    "javax/net/ssl/SSLEngine",
    "javax/net/ssl/SSLException",
    "javax/net/ssl/SSLHandshakeException",
    "javax/net/ssl/SSLParameters",
    "javax/net/ssl/SSLPeerUnverifiedException",
    "javax/net/ssl/SSLServerSocketFactory",
    "javax/net/ssl/SSLSession",
    "javax/net/ssl/SSLSessionBindingEvent",
    "javax/net/ssl/SSLSessionBindingListener",
    "javax/net/ssl/SSLSessionContext",
    "javax/net/ssl/SSLSocket",
    "javax/net/ssl/SSLSocketFactory",
    "javax/net/ssl/TrustManager",
    "javax/net/ssl/X509ExtendedTrustManager",
    "javax/net/ssl/X509TrustManager",
    "javax/security/auth/x500/X500Principal",
    "jdk/internal/math/DoubleConsts",
    "jdk/internal/math/DoubleToDecimal",
    "jdk/internal/math/FDBigInteger",
    "jdk/internal/math/FloatConsts",
    "jdk/internal/math/FloatToDecimal",
    "jdk/internal/math/FloatingDecimal",
    "jdk/internal/math/FormattedFPDecimal",
    "jdk/internal/math/MathUtils",
    "jdk/internal/misc/ExtendedMapMode",
    "jdk/internal/misc/InternalLock",
    "jdk/internal/org/xml/sax/Attributes",
    "jdk/internal/org/xml/sax/ContentHandler",
    "jdk/internal/org/xml/sax/DTDHandler",
    "jdk/internal/org/xml/sax/EntityResolver",
    "jdk/internal/org/xml/sax/ErrorHandler",
    "jdk/internal/org/xml/sax/InputSource",
    "jdk/internal/org/xml/sax/Locator",
    "jdk/internal/org/xml/sax/SAXException",
    "jdk/internal/org/xml/sax/SAXParseException",
    "jdk/internal/org/xml/sax/helpers/DefaultHandler",
    "jdk/internal/ref/Cleaner",
    "jdk/internal/ref/PhantomCleanable",
    "jdk/internal/util/NullableKeyValueHolder",
    "jdk/internal/util/Preconditions",
    "jdk/internal/util/random/RandomSupport",
    "jdk/internal/util/xml/PropertiesDefaultHandler",
    "jdk/internal/util/xml/SAXParser",
    "jdk/internal/util/xml/XMLStreamException",
    "jdk/internal/util/xml/impl/Attrs",
    "jdk/internal/util/xml/impl/Input",
    "jdk/internal/util/xml/impl/Pair",
    "jdk/internal/util/xml/impl/Parser",
    "jdk/internal/util/xml/impl/ParserSAX",
    "jdk/internal/util/xml/impl/ReaderUTF16",
    "jdk/internal/util/xml/impl/ReaderUTF8",
    "jdk/internal/util/xml/impl/SAXParserImpl",
    "sun/net/ApplicationProxy",
    "sun/net/ConnectionResetException",
    "sun/net/InetAddressCachePolicy",
    "sun/net/NetHooks",
    "sun/net/NetProperties",
    "sun/net/NetworkClient",
    "sun/net/PlatformSocketImpl",
    "sun/net/ProgressMonitor",
    "sun/net/ProgressSource",
    "sun/net/ResolverProviderConfiguration",
    "sun/net/ResourceManager",
    "sun/net/SocksProxy",
    "sun/net/ext/ExtendedSocketOptions",
    "sun/net/spi/DefaultProxySelector",
    "sun/net/util/IPAddressUtil",
    "sun/net/util/ProxyUtil",
    "sun/net/util/SocketExceptions",
    "sun/net/www/HeaderParser",
    "sun/net/www/MessageHeader",
    "sun/net/www/MessageHeader$HeaderIterator",
    "sun/net/www/MeteredStream",
    "sun/net/www/ParseUtil",
    "sun/net/www/URLConnection",
    "sun/net/www/http/ChunkedInputStream",
    "sun/net/www/http/ChunkedOutputStream",
    "sun/net/www/http/ClientVector",
    "sun/net/www/http/HttpClient",
    "sun/net/www/http/Hurryable",
    "sun/net/www/http/KeepAliveCache",
    "sun/net/www/http/KeepAliveCleanerEntry",
    "sun/net/www/http/KeepAliveEntry",
    "sun/net/www/http/KeepAliveKey",
    "sun/net/www/http/KeepAliveStream",
    "sun/net/www/http/KeepAliveStreamCleaner",
    "sun/net/www/http/PosterOutputStream",
    "sun/net/www/protocol/file/FileURLConnection",
    "sun/net/www/protocol/file/Handler",
    "sun/net/www/protocol/http/AuthCache",
    "sun/net/www/protocol/http/AuthCacheImpl",
    "sun/net/www/protocol/http/AuthCacheValue",
    "sun/net/www/protocol/http/AuthScheme",
    "sun/net/www/protocol/http/AuthenticationHeader",
    "sun/net/www/protocol/http/AuthenticationInfo",
    "sun/net/www/protocol/http/AuthenticatorKeys",
    "sun/net/www/protocol/http/BasicAuthentication",
    "sun/net/www/protocol/http/EmptyInputStream",
    "sun/net/www/protocol/http/Handler",
    "sun/net/www/protocol/http/HttpAuthenticator",
    "sun/net/www/protocol/http/HttpCallerInfo",
    "sun/net/www/protocol/http/HttpURLConnection",
    "sun/net/www/protocol/https/AbstractDelegateHttpsURLConnection",
    "sun/net/www/protocol/https/DelegateHttpsURLConnection",
    "sun/net/www/protocol/https/Handler",
    "sun/net/www/protocol/https/HttpsClient",
    "sun/net/www/protocol/https/HttpsURLConnectionImpl",
    "sun/net/www/protocol/jar/Handler",
    "sun/nio/ch/AllocatedNativeObject",
    "sun/nio/ch/Cancellable",
    "sun/nio/ch/ChannelInputStream",
    "sun/nio/ch/ChannelOutputStream",
    "sun/nio/ch/CompletedFuture",
    "sun/nio/ch/DirectBuffer",
    "sun/nio/ch/EventFD",
    "sun/nio/ch/ExtendedSocketOption",
    "sun/nio/ch/FileChannelImpl",
    "sun/nio/ch/FileChannelImpl$1",
    "sun/nio/ch/FileChannelImpl$2",
    "sun/nio/ch/FileChannelImpl$3",
    "sun/nio/ch/FileChannelImpl$Closer",
    "sun/nio/ch/FileChannelImpl$DefaultUnmapper",
    "sun/nio/ch/FileChannelImpl$SyncUnmapper",
    "sun/nio/ch/FileChannelImpl$Unmapper",
    "sun/nio/ch/FileDispatcher",
    "sun/nio/ch/FileDispatcherImpl",
    "sun/nio/ch/FileKey",
    "sun/nio/ch/FileLockImpl",
    "sun/nio/ch/FileLockTable",
    "sun/nio/ch/FileLockTable$FileLockReference",
    "sun/nio/ch/Groupable",
    "sun/nio/ch/IOStatus",
    "sun/nio/ch/IOUtil",
    "sun/nio/ch/IOUtil$LinkedRunnable",
    "sun/nio/ch/IOUtil$Releaser",
    "sun/nio/ch/InheritedChannel",
    "sun/nio/ch/Interruptible",
    "sun/nio/ch/Invoker",
    "sun/nio/ch/Invoker$1",
    "sun/nio/ch/Invoker$2",
    "sun/nio/ch/Invoker$3",
    "sun/nio/ch/Invoker$GroupAndInvokeCount",
    "sun/nio/ch/MembershipKeyImpl",
    "sun/nio/ch/MembershipKeyImpl$Type4",
    "sun/nio/ch/MembershipKeyImpl$Type6",
    "sun/nio/ch/MembershipRegistry",
    "sun/nio/ch/MembershipRegistry$ThrowingConsumer",
    "sun/nio/ch/NativeDispatcher",
    "sun/nio/ch/NativeObject",
    "sun/nio/ch/NativeThread",
    "sun/nio/ch/NativeThreadSet",
    "sun/nio/ch/Net",
    "sun/nio/ch/Net$1",
    "sun/nio/ch/Net$2",
    "sun/nio/ch/NioSocketImpl",
    "sun/nio/ch/OptionKey",
    "sun/nio/ch/PendingFuture",
    "sun/nio/ch/Port",
    "sun/nio/ch/Port$1",
    "sun/nio/ch/Reflect",
    "sun/nio/ch/Reflect$1",
    "sun/nio/ch/Reflect$ReflectionError",
    "sun/nio/ch/SelChImpl",
    "sun/nio/ch/SinkChannelImpl",
    "sun/nio/ch/SocketDispatcher",
    "sun/nio/ch/SocketOptionRegistry",
    "sun/nio/ch/SourceChannelImpl",
    "sun/nio/ch/Streams",
    "sun/nio/ch/ThreadPool",
    "sun/nio/ch/ThreadPool$DefaultThreadPoolHolder",
    "sun/nio/ch/UnixDispatcher",
    "sun/nio/ch/UnixFileDispatcherImpl",
    "sun/nio/ch/Util",
    "sun/nio/ch/Util$1",
    "sun/nio/ch/Util$2",
    "sun/nio/ch/Util$BufferCache",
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
    "sun/nio/cs/UTF_32",
    "sun/nio/cs/UTF_32BE",
    "sun/nio/cs/UTF_32Coder",
    "sun/nio/cs/UTF_8",
    "sun/nio/cs/Unicode",
    "sun/nio/cs/UnicodeDecoder",
    "sun/nio/cs/UnicodeEncoder",
    "sun/nio/fs/AbstractAclFileAttributeView",
    "sun/nio/fs/AbstractBasicFileAttributeView",
    "sun/nio/fs/AbstractBasicFileAttributeView$AttributesBuilder",
    "sun/nio/fs/AbstractFileSystemProvider",
    "sun/nio/fs/AbstractWatchKey",
    "sun/nio/fs/AbstractWatchKey$Event",
    "sun/nio/fs/AbstractWatchKey$State",
    "sun/nio/fs/BasicFileAttributesHolder",
    "sun/nio/fs/BsdFileAttributeViews",
    "sun/nio/fs/BsdFileAttributeViews$Basic",
    "sun/nio/fs/BsdFileAttributeViews$Posix",
    "sun/nio/fs/BsdFileAttributeViews$Unix",
    "sun/nio/fs/BsdFileSystem",
    "sun/nio/fs/BsdFileSystem$SupportedFileFileAttributeViewsHolder",
    "sun/nio/fs/BsdFileSystemProvider",
    "sun/nio/fs/BsdNativeDispatcher",
    "sun/nio/fs/Cancellable",
    "sun/nio/fs/DefaultFileSystemProvider",
    "sun/nio/fs/DynamicFileAttributeView",
    "sun/nio/fs/ExtendedOptions",
    "sun/nio/fs/ExtendedOptions$InternalOption",
    "sun/nio/fs/ExtendedOptions$Wrapper",
    "sun/nio/fs/FileOwnerAttributeViewImpl",
    "sun/nio/fs/Globs",
    "sun/nio/fs/LinuxFileSystem",
    "sun/nio/fs/LinuxFileSystem$SupportedFileFileAttributeViewsHolder",
    "sun/nio/fs/LinuxFileSystemProvider",
    "sun/nio/fs/LinuxNativeDispatcher",
    "sun/nio/fs/MacOSXFileSystem",
    "sun/nio/fs/MacOSXFileSystemProvider",
    "sun/nio/fs/NativeBuffer",
    "sun/nio/fs/NativeBuffer$Deallocator",
    "sun/nio/fs/NativeBuffers",
    "sun/nio/fs/NativeBuffers$1",
    "sun/nio/fs/UnixChannelFactory",
    "sun/nio/fs/UnixChannelFactory$1",
    "sun/nio/fs/UnixChannelFactory$Flags",
    "sun/nio/fs/UnixConstants",
    "sun/nio/fs/UnixDirectoryStream",
    "sun/nio/fs/UnixDirectoryStream$UnixDirectoryIterator",
    "sun/nio/fs/UnixException",
    "sun/nio/fs/UnixFileAttributeViews",
    "sun/nio/fs/UnixFileAttributeViews$Basic",
    "sun/nio/fs/UnixFileAttributeViews$Posix",
    "sun/nio/fs/UnixFileAttributeViews$Unix",
    "sun/nio/fs/UnixFileAttributes",
    "sun/nio/fs/UnixFileAttributes$UnixAsBasicFileAttributes",
    "sun/nio/fs/UnixFileKey",
    "sun/nio/fs/UnixFileModeAttribute",
    "sun/nio/fs/UnixFileModeAttribute$1",
    "sun/nio/fs/UnixFileStore",
    "sun/nio/fs/UnixFileStore$1",
    "sun/nio/fs/UnixFileStore$FeatureStatus",
    "sun/nio/fs/UnixFileStoreAttributes",
    "sun/nio/fs/UnixFileSystem",
    "sun/nio/fs/UnixFileSystem$1",
    "sun/nio/fs/UnixFileSystem$2",
    "sun/nio/fs/UnixFileSystem$3",
    "sun/nio/fs/UnixFileSystem$4",
    "sun/nio/fs/UnixFileSystem$FileStoreIterator",
    "sun/nio/fs/UnixFileSystem$Flags",
    "sun/nio/fs/UnixFileSystem$LookupService",
    "sun/nio/fs/UnixFileSystem$LookupService$1",
    "sun/nio/fs/UnixFileSystemProvider",
    "sun/nio/fs/UnixFileSystemProvider$1",
    "sun/nio/fs/UnixFileSystemProvider$2",
    "sun/nio/fs/UnixFileSystemProvider$3",
    "sun/nio/fs/UnixMountEntry",
    "sun/nio/fs/UnixNativeDispatcher",
    "sun/nio/fs/UnixPath",
    "sun/nio/fs/UnixUriUtils",
    "sun/nio/fs/UnixUserPrincipals",
    "sun/nio/fs/UnixUserPrincipals$Group",
    "sun/nio/fs/UnixUserPrincipals$User",
    "sun/nio/fs/Util",
    "sun/reflect/generics/factory/CoreReflectionFactory",
    "sun/reflect/generics/factory/GenericsFactory",
    "sun/reflect/generics/parser/SignatureParser",
    "sun/reflect/generics/reflectiveObjects/GenericArrayTypeImpl",
    "sun/reflect/generics/reflectiveObjects/LazyReflectiveObjectGenerator",
    "sun/reflect/generics/reflectiveObjects/NotImplementedException",
    "sun/reflect/generics/reflectiveObjects/ParameterizedTypeImpl",
    "sun/reflect/generics/reflectiveObjects/TypeVariableImpl",
    "sun/reflect/generics/reflectiveObjects/WildcardTypeImpl",
    "sun/reflect/generics/repository/AbstractRepository",
    "sun/reflect/generics/repository/ClassRepository",
    "sun/reflect/generics/repository/ConstructorRepository",
    "sun/reflect/generics/repository/FieldRepository",
    "sun/reflect/generics/repository/GenericDeclRepository",
    "sun/reflect/generics/repository/MethodRepository",
    "sun/reflect/generics/scope/AbstractScope",
    "sun/reflect/generics/scope/ClassScope",
    "sun/reflect/generics/scope/ConstructorScope",
    "sun/reflect/generics/scope/DummyScope",
    "sun/reflect/generics/scope/MethodScope",
    "sun/reflect/generics/scope/Scope",
    "sun/reflect/generics/tree/ArrayTypeSignature",
    "sun/reflect/generics/tree/BaseType",
    "sun/reflect/generics/tree/BooleanSignature",
    "sun/reflect/generics/tree/BottomSignature",
    "sun/reflect/generics/tree/ByteSignature",
    "sun/reflect/generics/tree/CharSignature",
    "sun/reflect/generics/tree/ClassSignature",
    "sun/reflect/generics/tree/ClassTypeSignature",
    "sun/reflect/generics/tree/DoubleSignature",
    "sun/reflect/generics/tree/FieldTypeSignature",
    "sun/reflect/generics/tree/FloatSignature",
    "sun/reflect/generics/tree/FormalTypeParameter",
    "sun/reflect/generics/tree/IntSignature",
    "sun/reflect/generics/tree/LongSignature",
    "sun/reflect/generics/tree/MethodTypeSignature",
    "sun/reflect/generics/tree/ReturnType",
    "sun/reflect/generics/tree/ShortSignature",
    "sun/reflect/generics/tree/Signature",
    "sun/reflect/generics/tree/SimpleClassTypeSignature",
    "sun/reflect/generics/tree/Tree",
    "sun/reflect/generics/tree/TypeArgument",
    "sun/reflect/generics/tree/TypeSignature",
    "sun/reflect/generics/tree/TypeTree",
    "sun/reflect/generics/tree/TypeVariableSignature",
    "sun/reflect/generics/tree/VoidDescriptor",
    "sun/reflect/generics/tree/Wildcard",
    "sun/reflect/generics/visitor/Reifier",
    "sun/reflect/generics/visitor/TypeTreeVisitor",
    "sun/reflect/generics/visitor/Visitor",
    "sun/security/action/GetBooleanAction",
    "sun/security/action/GetIntegerAction",
    "sun/security/pkcs/PKCS9Attribute",
    "sun/security/ssl/BaseSSLSocketImpl",
    "sun/security/ssl/SSLContextImpl",
    "sun/security/ssl/SSLLogger",
    "sun/security/ssl/SSLSessionImpl",
    "sun/security/ssl/SSLSocketFactoryImpl",
    "sun/security/ssl/SSLSocketImpl",
    "sun/security/ssl/SystemTLS",
    "sun/security/ssl/Utilities",
    "sun/security/util/BitArray",
    "sun/security/util/ByteArrayLexOrder",
    "sun/security/util/ByteArrayTagOrder",
    "sun/security/util/Debug",
    "sun/security/util/DerEncoder",
    "sun/security/util/DerIndefLenConverter",
    "sun/security/util/DerInputStream",
    "sun/security/util/DerOutputStream",
    "sun/security/util/DerValue",
    "sun/security/util/HexDumpEncoder",
    "sun/security/util/HostnameChecker",
    "sun/security/util/KnownOIDs",
    "sun/security/util/ObjectIdentifier",
    "sun/security/util/RegisteredDomain",
    "sun/security/util/SecurityConstants",
    "sun/security/util/SecurityProviderConstants",
    "sun/security/x509/AVA",
    "sun/security/x509/AVAComparator",
    "sun/security/x509/AVAKeyword",
    "sun/security/x509/AccessDescription",
    "sun/security/x509/AlgorithmId",
    "sun/security/x509/AuthorityInfoAccessExtension",
    "sun/security/x509/AuthorityKeyIdentifierExtension",
    "sun/security/x509/BasicConstraintsExtension",
    "sun/security/x509/CRLDistributionPointsExtension",
    "sun/security/x509/CertificateAlgorithmId",
    "sun/security/x509/CertificateExtensions",
    "sun/security/x509/CertificatePoliciesExtension",
    "sun/security/x509/CertificatePolicyId",
    "sun/security/x509/CertificatePolicyMap",
    "sun/security/x509/CertificatePolicySet",
    "sun/security/x509/CertificateSerialNumber",
    "sun/security/x509/CertificateValidity",
    "sun/security/x509/CertificateVersion",
    "sun/security/x509/CertificateX509Key",
    "sun/security/x509/DNSName",
    "sun/security/x509/DistributionPoint",
    "sun/security/x509/DistributionPointName",
    "sun/security/x509/EDIPartyName",
    "sun/security/x509/ExtendedKeyUsageExtension",
    "sun/security/x509/Extension",
    "sun/security/x509/FreshestCRLExtension",
    "sun/security/x509/GeneralName",
    "sun/security/x509/GeneralNameInterface",
    "sun/security/x509/GeneralNames",
    "sun/security/x509/GeneralSubtree",
    "sun/security/x509/GeneralSubtrees",
    "sun/security/x509/IPAddressName",
    "sun/security/x509/InhibitAnyPolicyExtension",
    "sun/security/x509/IssuerAlternativeNameExtension",
    "sun/security/x509/KeyIdentifier",
    "sun/security/x509/KeyUsageExtension",
    "sun/security/x509/NameConstraintsExtension",
    "sun/security/x509/NetscapeCertTypeExtension",
    "sun/security/x509/OCSPNoCheckExtension",
    "sun/security/x509/OIDMap",
    "sun/security/x509/OIDName",
    "sun/security/x509/OtherName",
    "sun/security/x509/PKIXExtensions",
    "sun/security/x509/PolicyConstraintsExtension",
    "sun/security/x509/PolicyInformation",
    "sun/security/x509/PolicyMappingsExtension",
    "sun/security/x509/PrivateKeyUsageExtension",
    "sun/security/x509/RDN",
    "sun/security/x509/RFC822Name",
    "sun/security/x509/ReasonFlags",
    "sun/security/x509/SerialNumber",
    "sun/security/x509/SubjectAlternativeNameExtension",
    "sun/security/x509/SubjectInfoAccessExtension",
    "sun/security/x509/SubjectKeyIdentifierExtension",
    "sun/security/x509/URIName",
    "sun/security/x509/UniqueIdentity",
    "sun/security/x509/UnparseableExtension",
    "sun/security/x509/X400Address",
    "sun/security/x509/X500Name",
    "sun/security/x509/X509CertImpl",
    "sun/security/x509/X509CertInfo",
    "sun/security/x509/X509Key",
    "sun/util/PreHashedMap",
    "sun/util/calendar/AbstractCalendar",
    "sun/util/calendar/BaseCalendar",
    "sun/util/calendar/CalendarDate",
    "sun/util/calendar/CalendarSystem",
    "sun/util/calendar/CalendarUtils",
    "sun/util/calendar/Era",
    "sun/util/calendar/Gregorian",
    "sun/util/calendar/ImmutableGregorianDate",
    "sun/util/calendar/JulianCalendar",
    "sun/util/calendar/LocalGregorianCalendar",
    "sun/util/calendar/ZoneInfo",
    "sun/util/calendar/ZoneInfoFile",
    "sun/util/locale/provider/AvailableLanguageTags",
    "sun/util/locale/provider/DecimalFormatSymbolsProviderImpl",
    "sun/util/locale/provider/NumberFormatProviderImpl",
]

/// Privileged actions of those classes that stay unloaded, so they abort if
/// reached. Their callers never get to run them.
let leftOutJDKActions: Set<String> = [
    "java/net/InetAddress$HostsFileResolver",
    "java/nio/file/spi/FileSystemProvider$1",
    "jdk/internal/ref/Cleaner$1",
    "sun/nio/ch/Util$3",
    "sun/nio/ch/Util$4",
]

/// The module that a default build loads a class from when reachable code
/// names it, or nil if no catalog lists the class.
func onDemandModule(of name: String) -> String? {
    if leftOutJDKActions.contains(name) { return nil }
    let outer = String(name.prefix { $0 != "$" })
    if name.hasPrefix("java/util/stream/") || addedMethodOwner(outer) != nil || onDemandJDKClasses.contains(outer)
        || onDemandJDKClasses.contains(name)
    {
        return "java.base"
    }
    if onDemandDesktopClasses.contains(outer) { return "java.desktop" }
    if onDemandXMLClasses.contains(outer) { return "java.xml" }
    if onDemandNamingClasses.contains(outer) { return "java.naming" }
    return nil
}

/// Loads `onDemandJDKClasses` from a JDK. The jmod is indexed at the first
/// request, so builds that never ask do not pay for it.
final class OnDemandJDKCatalog: @unchecked Sendable {
    private let javaHome: String
    /// Holds classes of Spacebound that replace those of the JDK. Their sources
    /// are in `runtime/java`.
    private let replacements: URL
    private let lock = NSLock()
    private var indexes: [String: JmodClassIndex] = [:]
    private var cache: [String: ClassFile] = [:]

    init(javaHome: String, runtimeDirectory: String) {
        self.javaHome = javaHome
        replacements = URL(fileURLWithPath: runtimeDirectory).appendingPathComponent("classes")
    }

    func load(binary name: String) throws -> ClassFile? {
        guard let module = onDemandModule(of: name) else { return nil }
        return try lock.withLock {
            if let cached = cache[name] { return cached }
            let replacement = replacements.appendingPathComponent(name + ".class")
            if let data = try? Data(contentsOf: replacement) {
                let parsed = try ClassFile.parse(data, source: replacement.path)
                cache[name] = parsed
                return parsed
            }
            let index = try indexes[module] ?? JmodClassIndex(javaHome: javaHome, module: module)
            indexes[module] = index
            guard let item = try index.read(name) else { return nil }
            let parsed = try ClassFile.parse(item.data, source: item.entry)
            cache[name] = parsed
            return parsed
        }
    }

    /// A class of `java.base` that the runtime provides instead, for the list
    /// of its members.
    func declaration(of name: String) throws -> ClassFile? {
        try lock.withLock {
            let index = try indexes["java.base"] ?? JmodClassIndex(javaHome: javaHome)
            indexes["java.base"] = index
            return try index.read(name).map { try ClassFile.parse($0.data, source: $0.entry) }
        }
    }

    /// The `jdkDataFiles` that the classes of a build read.
    func dataFiles(for classes: [String: ClassFile]) throws -> [String: [UInt8]] {
        let needed = jdkDataFiles.filter { $0.readers.contains { classes[$0] != nil } }
        guard !needed.isEmpty else { return [:] }
        return try lock.withLock {
            let index = try indexes["java.base"] ?? JmodClassIndex(javaHome: javaHome)
            indexes["java.base"] = index
            var contents: [String: [UInt8]] = [:]
            for file in needed { contents[file.path] = try index.readFile(file.path) }
            return contents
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
    externalOwnerSites: Bool = true,
    keepsNamedConstructors: Bool = false,
    expressions: ExpressionNames = ExpressionNames(),
    findServiceProviders: () -> [String: [String]] = { [:] }
) -> ReachabilityResult {
    let maximum = maximumFormatSuppression(classes: classes)
    if maximum.isEmpty {
        return computeReachability(
            entries: entries, classes: &classes, includeObjectToString: includeObjectToString,
            skipBody: skipBody, loadClass: loadClass, externalOwnerSites: externalOwnerSites,
            keepsNamedConstructors: keepsNamedConstructors, expressions: expressions,
            findServiceProviders: findServiceProviders)
    }
    var dead = maximum
    var includeToString = includeObjectToString
    for _ in 0 ..< 8 {
        let reachability = computeReachability(
            entries: entries, classes: &classes, includeObjectToString: includeToString,
            skipBody: skipBody, deadInvokes: dead, loadClass: loadClass,
            externalOwnerSites: externalOwnerSites,
            keepsNamedConstructors: keepsNamedConstructors, expressions: expressions,
            findServiceProviders: findServiceProviders)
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
        skipBody: skipBody, loadClass: loadClass, externalOwnerSites: externalOwnerSites,
            keepsNamedConstructors: keepsNamedConstructors, expressions: expressions,
            findServiceProviders: findServiceProviders)
}
