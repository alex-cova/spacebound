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

/// The packages of the JDK below `javax`. Libraries have others there, such as
/// `javax.inject`, `javax.money` and `javax.xml.bind`.
private let platformExtensions = [
    "accessibility/", "annotation/processing/", "crypto/", "imageio/", "lang/model/", "management/", "naming/",
    "net/", "print/", "rmi/ssl/", "script/", "security/auth/", "security/cert/", "security/sasl/", "smartcardio/",
    "sound/", "sql/", "swing/", "tools/", "transaction/xa/", "xml/XMLConstants", "xml/catalog/", "xml/crypto/",
    "xml/datatype/", "xml/namespace/", "xml/parsers/", "xml/stream/", "xml/transform/", "xml/validation/",
    "xml/xpath/",
]
