/// Packages the JDK's own modules define. A class in one of them that is not
/// loaded is a gap in Spacebound, not a missing library.
public func isPlatformClassName(_ name: String) -> Bool {
    let prefixes = [
        "java/", "javax/", "jdk/", "sun/", "com/sun/", "netscape/javascript/",
        "org/ietf/jgss/", "org/w3c/dom/", "org/xml/sax/", "org/jcp/xml/dsig/",
    ]
    return prefixes.contains { name.hasPrefix($0) }
}
