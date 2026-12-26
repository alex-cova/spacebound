import ClassFile

/// Classes of `java.base` that list what a security provider has: the kind of
/// service, the name of the algorithm and the class, one constant after the
/// other. `Provider.Service` makes the objects by the name of the class.
private let providerTables: Set<String> = [
    "sun/security/provider/SunEntries", "sun/security/rsa/SunRsaSignEntries", "com/sun/crypto/provider/SunJCE",
]

/// The classes that a method of such a list names. Each counts once the
/// program has the class that gives out its kind of service, such as
/// `java.security.MessageDigest`.
func providedServices(by method: MethodRef, in classFile: ClassFile, code: CodeAttribute) -> [ReachabilityHint] {
    guard providerTables.contains(method.className) else { return [] }
    var kind: String?
    var hints: [ReachabilityHint] = []
    for insn in code.instructions {
        guard insn.opcode == .ldc || insn.opcode == .ldcW, case .constantPool(let index) = insn.operand,
            case .string(let place) = try? classFile.pool.entry(at: index, source: classFile.thisClass),
            let text = try? classFile.pool.utf8(at: place, source: classFile.thisClass)
        else { continue }
        if text.hasPrefix("sun.security.") || text.hasPrefix("com.sun.crypto.") {
            guard let kind else { continue }
            var hint = ReachabilityHint(type: text.replacingOccurrences(of: ".", with: "/"), condition: kind)
            hint.publicConstructors = true
            hints.append(hint)
        } else if let known = serviceKinds[text] {
            kind = known
        }
    }
    return hints
}

/// `SecureRandom` is missing: the runtime has its own.
private let serviceKinds: [String: String] = {
    let security = [
        "Signature", "KeyPairGenerator", "MessageDigest", "AlgorithmParameterGenerator", "AlgorithmParameters",
        "KeyFactory", "KeyStore",
    ]
    let certificates = ["CertificateFactory", "CertPathBuilder", "CertPathValidator", "CertStore"]
    let crypto = ["Cipher", "KeyAgreement", "KeyGenerator", "Mac", "SecretKeyFactory", "KEM"]
    return Dictionary(uniqueKeysWithValues:
        security.map { ($0, "java/security/\($0)") } + certificates.map { ($0, "java/security/cert/\($0)") }
            + crypto.map { ($0, "javax/crypto/\($0)") })
}()
