/// Packages the JDK's own modules define. A class in one of them that is not
/// loaded is a gap in Spacebound, not a missing library.
public func isPlatformClassName(_ name: String) -> Bool {
    if name.hasPrefix("javax/") { return platformExtensions.contains { name.dropFirst("javax/".count).hasPrefix($0) } }
    let prefixes = [
        "java/", "jdk/", "sun/", "com/sun/", "netscape/javascript/",
        "org/ietf/jgss/", "org/w3c/dom/", "org/xml/sax/", "org/jcp/xml/dsig/", "apple/",
    ]
    return prefixes.contains { name.hasPrefix($0) }
}

/// Whether a call of a native method of this class throws `UnsatisfiedLinkError`:
/// no library is loaded for the program's own classes, or for the JDK's classes
/// that use another library of the system and do without it if it is not there.
/// `System.loadLibrary` has told them so before.
public func hasNoNativeLibrary(_ name: String) -> Bool {
    !isPlatformClassName(name) || name.hasPrefix("sun/security/jgss/wrapper/")
}

/// The packages of the JDK below `javax`. Libraries have others there, such as
/// `javax.inject`, `javax.money` and `javax.xml.bind`.
private let platformExtensions = [
    "accessibility/", "annotation/processing/", "crypto/", "imageio/", "lang/model/", "management/", "naming/",
    "net/", "print/", "rmi/ssl/", "script/", "security/auth/", "security/cert/", "security/sasl/", "smartcardio/",
    "sound/", "sql/", "swing/", "tools/", "transaction/xa/", "xml/XMLConstants", "xml/catalog/", "xml/crypto/",
    "xml/datatype/", "xml/namespace/", "xml/parsers/", "xml/stream/", "xml/transform/", "xml/validation/",
    "xml/xpath/",
]
