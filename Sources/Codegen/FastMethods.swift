import Analysis

private enum FastField {
    /// The object in a field of `this`, which a superclass can have.
    case object(String, of: String? = nil)
    /// Where a field of `this` is.
    case place(String)
    /// How far that field is from the start of another object.
    case offset(String, of: String)
}

/// A method of the JDK that calls a function of `runtime/sb_fast.h` before its
/// own code, which runs if the function returns 0 or null. The function takes
/// the fields and then the parameters.
private struct FastMethod {
    let function: String
    var fields: [FastField] = []
    /// Which parameter a method returns that has an `int` for its result.
    var result: Int?
}

/// The JVM has code of its own for these methods too. In the JDK they are apart
/// from the checks of their arguments, which their callers make.
private let fastMethods: [String: FastMethod] = [
    "java/math/BigInteger.implMontgomeryMultiply": FastMethod(function: "spacebound_fast_montgomery_multiply"),
    "java/math/BigInteger.implMontgomerySquare": FastMethod(function: "spacebound_fast_montgomery_square"),
    "java/math/BigInteger.implMultiplyToLen": FastMethod(function: "spacebound_fast_multiply"),
    "java/math/BigInteger.implSquareToLen": FastMethod(function: "spacebound_fast_square"),
    "com/sun/crypto/provider/GHASH.processBlocks": FastMethod(function: "spacebound_fast_ghash"),
    "com/sun/crypto/provider/AESCrypt.implEncryptBlock":
        FastMethod(function: "spacebound_fast_aes_encrypt", fields: [.object("K:[I")]),
    "com/sun/crypto/provider/AESCrypt.implDecryptBlock":
        FastMethod(function: "spacebound_fast_aes_decrypt", fields: [.object("K:[I")]),
    "com/sun/crypto/provider/CounterMode.implCrypt": FastMethod(
        function: "spacebound_fast_counter_mode",
        fields: [
            .object(
                "embeddedCipher:Lcom/sun/crypto/provider/SymmetricCipher;", of: "com/sun/crypto/provider/FeedbackCipher"),
            .object("counter:[B"),
            .object("encryptedCounter:[B"),
            .place("used:I"), .offset("K:[I", of: "com/sun/crypto/provider/AESCrypt"),
        ],
        result: 2),
    "sun/security/provider/SHA.implCompress0":
        FastMethod(function: "spacebound_fast_sha1", fields: [.object("state:[I")]),
    "sun/security/provider/SHA2.implCompress0":
        FastMethod(function: "spacebound_fast_sha256", fields: [.object("state:[I")]),
    "sun/security/provider/SHA5.implCompress0":
        FastMethod(function: "spacebound_fast_sha512", fields: [.object("state:[J")]),
    "sun/security/provider/MD5.implCompress0":
        FastMethod(function: "spacebound_fast_md5", fields: [.object("state:[I")]),
]

extension MethodEmitter {
    /// Comes after the parameters are in their slots, so the code of the method
    /// can go on as if nothing had happened.
    mutating func emitFastMethod(name: String, returns: JvmType?, parameters: [JvmType]) throws {
        guard let fast = fastMethods[classFile.thisClass + "." + name] else { return }
        var types: [String] = [], values: [String] = []
        for field in fast.fields {
            switch field {
            case .object(let key, let owner):
                let address = try fieldAddress(
                    key, of: owner ?? classFile.thisClass, in: "%this", offset: 0)
                let value = fresh("%fst")
                emit("  \(value) = load ptr, ptr \(address)")
                types.append("ptr")
                values.append("ptr \(value)")
            case .place(let key):
                types.append("ptr")
                values.append("ptr " + (try fieldAddress(key, of: classFile.thisClass, in: "%this", offset: 0)))
            case .offset(let key, let owner):
                // Without the class, there is no such object.
                guard
                    let slot = try? instanceLayout(
                        of: owner, hierarchy: context.hierarchy, context: methodContext
                    ).fields[key]
                else { return }
                types.append("i64")
                values.append("i64 \(slot.byteOffset)")
            }
        }
        for (i, type) in parameters.enumerated() {
            let llvm = type == .int ? "i32" : type == .long ? "i64" : "ptr"
            types.append(llvm)
            values.append("\(llvm) %p\(i)")
        }
        let isObject = returns != nil && fast.result == nil
        let result = isObject ? "ptr" : "i32"
        declares.insert("declare \(result) @\(fast.function)(\(types.joined(separator: ", ")))")
        let done = fresh("%fst"), isDone = fresh("%fst")
        emit("  \(done) = call \(result) @\(fast.function)(\(values.joined(separator: ", ")))")
        emit("  \(isDone) = icmp ne \(result) \(done), \(isObject ? "null" : "0")")
        emit("  br i1 \(isDone), label %fast_done, label %fast_body")
        emit("fast_done:")
        emit(isObject ? "  ret ptr \(done)" : fast.result.map { "  ret i32 %p\($0)" } ?? "  ret void")
        emit("fast_body:")
    }
}
