import ClassFile

/// Classes of `java.base` that list what a security provider has: the kind of
/// service, the name of the algorithm and the class, one constant after the
/// other. `Provider.Service` makes the objects by the name of the class.
private let providerTables: Set<String> = [
    "sun/security/provider/SunEntries", "sun/security/rsa/SunRsaSignEntries", "com/sun/crypto/provider/SunJCE",
    ellipticCurveProvider,
    // XML signatures register their services in an action of the constructor.
    xmlSignatureProvider + "$2",
]

/// The provider of `jdk.crypto.ec`, which the JDK finds as a service. See
/// `spacebound_service_module_provider`.
let ellipticCurveProvider = "sun/security/ec/SunEC"

/// The provider of `java.xml.crypto`.
let xmlSignatureProvider = "org/jcp/xml/dsig/internal/dom/XMLDSigRI"

/// Its contexts and signatures are not those of the JDK: `runtime/java` has a
/// context over the TLS library of the system. Its trust managers are.
private let secureSocketsProvider = "sun/security/ssl/SunJSSE"
private let algorithmsOfManagers: Set<String> = ["PKIX", "SunX509"]

let keyStoreClass = "java/security/KeyStore"
/// In place of the name of a class: the condition that the program itself, not
/// only the JDK, calls `KeyStore`. The JDK looks for the certificates in the
/// directory of a JDK, and goes on without them.
let keyStoreUse = "use of " + keyStoreClass

/// Whether the call can ask for a service of that provider. The JDK's own code
/// names most kinds of service, to check signed jars: a program that only
/// makes digests would have the arithmetic of all curves.
func usesEllipticCurves(caller: String, owner: String) -> Bool {
    guard !isPlatformClassName(caller) || caller.hasPrefix("sun/security/ssl/") || caller.hasPrefix("javax/net/ssl/")
    else { return false }
    return owner == "java/security/Security" || owner.hasPrefix(keyStoreClass) || owner.hasPrefix("java/security/cert/")
        || serviceKinds.values.contains(owner)
            && !["java/security/MessageDigest", "javax/crypto/Mac", "javax/crypto/KeyGenerator"].contains(owner)
}

/// The classes that a method of such a list names. Each counts once the
/// program has the class that gives out its kind of service, such as
/// `java.security.MessageDigest`.
func providedServices(by method: MethodRef, in classFile: ClassFile, code: CodeAttribute) -> [ReachabilityHint] {
    if method.name == "<init>", classFile.superClass == "sun/security/util/KeyStoreDelegator" {
        return keyStores(namedIn: code, of: classFile)
    }
    let isSecureSockets = method.className == secureSocketsProvider
    guard isSecureSockets || providerTables.contains(method.className) else { return [] }
    var kind: String?
    var hints: [ReachabilityHint] = []
    for insn in code.instructions {
        guard insn.opcode == .ldc || insn.opcode == .ldcW, case .constantPool(let index) = insn.operand,
            case .string(let place) = try? classFile.pool.entry(at: index, source: classFile.thisClass),
            let text = try? classFile.pool.utf8(at: place, source: classFile.thisClass)
        else { continue }
        if ["sun.security.", "com.sun.crypto.", "org.jcp.xml."].contains(where: text.hasPrefix) {
            guard let kind else { continue }
            // A property decides how the name of one class ends.
            for ending in text.hasSuffix("$") ? ["Current", "Legacy"] : [""] {
                let type = text.replacingOccurrences(of: ".", with: "/") + ending
                var hint = ReachabilityHint(type: type, condition: kind)
                hint.publicConstructors = true
                hints.append(hint)
            }
        } else if isSecureSockets, text.first?.isUppercase == true, !algorithmsOfManagers.contains(text) {
            kind = text.hasSuffix("ManagerFactory") ? "javax/net/ssl/" + text : nil
        } else if !isSecureSockets, let known = serviceKinds[text] {
            kind = known
        }
    }
    return hints
}

/// A key store that reads two formats passes the classes of both on, and makes
/// the objects by reflection.
private func keyStores(namedIn code: CodeAttribute, of classFile: ClassFile) -> [ReachabilityHint] {
    code.instructions.compactMap { insn in
        guard insn.opcode == .ldc || insn.opcode == .ldcW, case .constantPool(let index) = insn.operand,
            case .class(let place) = try? classFile.pool.entry(at: index, source: classFile.thisClass),
            let type = try? classFile.pool.utf8(at: place, source: classFile.thisClass)
        else { return nil }
        var hint = ReachabilityHint(type: type, condition: keyStoreUse)
        hint.publicConstructors = true
        return hint
    }
}

/// `SecureRandom` is missing: the runtime has its own.
private let serviceKinds: [String: String] = {
    let security = [
        "Signature", "KeyPairGenerator", "MessageDigest", "AlgorithmParameterGenerator", "AlgorithmParameters",
        "KeyFactory",
    ]
    let certificates = ["CertificateFactory", "CertPathBuilder", "CertPathValidator", "CertStore"]
    let crypto = ["Cipher", "KeyAgreement", "KeyGenerator", "Mac", "SecretKeyFactory", "KEM"]
    var kinds: [String: String] = ["KeyStore": keyStoreUse]
    for name in security { kinds[name] = "java/security/\(name)" }
    for name in certificates { kinds[name] = "java/security/cert/\(name)" }
    for name in crypto { kinds[name] = "javax/crypto/\(name)" }
    for name in ["XMLSignatureFactory", "TransformService"] { kinds[name] = "javax/xml/crypto/dsig/\(name)" }
    kinds["KeyInfoFactory"] = "javax/xml/crypto/dsig/keyinfo/KeyInfoFactory"
    return kinds
}()
