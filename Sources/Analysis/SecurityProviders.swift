import ClassFile

/// Classes of `java.base` that list what a security provider has: the kind of
/// service, the name of the algorithm and the class, one constant after the
/// other. `Provider.Service` makes the objects by the name of the class.
private let providerTables: Set<String> = [
    "sun/security/provider/SunEntries", "sun/security/rsa/SunRsaSignEntries", "com/sun/crypto/provider/SunJCE",
    ellipticCurveProvider,
]

/// The provider of `jdk.crypto.ec`, which the JDK finds as a service. See
/// `spacebound_service_module_provider`.
let ellipticCurveProvider = "sun/security/ec/SunEC"

/// Providers of other modules, which the JDK finds as services too, and the
/// classes with which a program asks for what they have. They make their
/// objects themselves, or by one of their constructors.
private let moduleProviders: [(providers: [String], users: Set<String>)] = [
    (["com/sun/security/sasl/Provider"], ["javax/security/sasl/Sasl"]),
    (["org/jcp/xml/dsig/internal/dom/XMLDSigRI"], [
        "javax/xml/crypto/dsig/XMLSignatureFactory", "javax/xml/crypto/dsig/keyinfo/KeyInfoFactory",
        "javax/xml/crypto/dsig/TransformService",
    ]),
    ([
        "L32X64MixRandom", "L64X128MixRandom", "L64X128StarStarRandom", "L64X256MixRandom", "L64X1024MixRandom",
        "L128X128MixRandom", "L128X256MixRandom", "L128X1024MixRandom", "Xoroshiro128PlusPlus", "Xoshiro256PlusPlus",
    ].map { "jdk/random/" + $0 } + ["java/security/SecureRandom", "java/util/Random", "java/util/SplittableRandom"],
     ["java/util/random/RandomGeneratorFactory"]),
]

func providersOfModules(usedBy owner: String) -> [String] {
    guard owner.hasPrefix("java") else { return [] }
    return moduleProviders.first { $0.users.contains(owner) }?.providers ?? []
}

/// Its contexts are for programs with keys. For the others `runtime/java` has
/// one over the TLS library of the system.
private let secureSocketsProvider = "sun/security/ssl/SunJSSE"
private let secureSocketsKinds: [String: String] = [
    "KeyManagerFactory": "javax/net/ssl/KeyManagerFactory", "TrustManagerFactory": "javax/net/ssl/TrustManagerFactory",
    "SSLContext": secureServerUse, "Signature": secureServerUse, "KeyStore": keyStoreUse,
]

let keyStoreClass = "java/security/KeyStore"
/// In place of the name of a class: the condition that the program itself, not
/// only the JDK, calls `KeyStore`. The JDK looks for the certificates in the
/// directory of a JDK, and goes on without them.
let keyStoreUse = "use of " + keyStoreClass
/// The condition that the program can have keys for its connections with TLS.
let secureServerUse = "use of keys with TLS"

/// Whether the program's call is about its own keys, or about sockets that
/// only a server has.
func usesKeysWithTLS(caller: String, owner: String, name: String) -> Bool {
    guard !isPlatformClassName(caller), owner.hasPrefix("javax/net/ssl/") else { return false }
    return owner == "javax/net/ssl/KeyManagerFactory" || owner == "javax/net/ssl/X509ExtendedKeyManager"
        || owner.hasPrefix("javax/net/ssl/SSLServerSocket") || name.hasPrefix("getServer")
}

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
        if text.hasPrefix("sun.security.") || text.hasPrefix("com.sun.crypto.") {
            guard let kind else { continue }
            // A property decides how the name of one class ends.
            for ending in text.hasSuffix("$") ? ["Current", "Legacy"] : [""] {
                let type = text.replacingOccurrences(of: ".", with: "/") + ending
                var hint = ReachabilityHint(type: type, condition: kind)
                hint.publicConstructors = true
                hints.append(hint)
            }
        } else if isSecureSockets {
            kind = secureSocketsKinds[text] ?? kind
        } else if let known = serviceKinds[text] {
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
    return Dictionary(uniqueKeysWithValues:
        [("KeyStore", keyStoreUse)] + security.map { ($0, "java/security/\($0)") } + certificates.map { ($0, "java/security/cert/\($0)") }
            + crypto.map { ($0, "javax/crypto/\($0)") })
}()
