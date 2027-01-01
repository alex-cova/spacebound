import Analysis

/// Methods of `BigInteger` that call a function of `runtime/crypto/bigint.c` before
/// their own code, which runs if the function returns null. The function takes
/// the parameters. The JVM has code of its own for these too, and the JDK checks
/// their arguments in the callers.
private let fastMethods: [String: String] = [
    "java/math/BigInteger.implMontgomeryMultiply": "spacebound_fast_montgomery_multiply",
    "java/math/BigInteger.implMontgomerySquare": "spacebound_fast_montgomery_square",
    "java/math/BigInteger.implMultiplyToLen": "spacebound_fast_multiply",
    "java/math/BigInteger.implSquareToLen": "spacebound_fast_square",
]

func hasFastMethod(_ name: String, of owner: String) -> Bool {
    fastMethods[owner + "." + name] != nil
}

extension MethodEmitter {
    /// Comes after the parameters are in their slots, so the code of the method
    /// can go on as if nothing had happened.
    mutating func emitFastMethod(name: String, parameters: [JvmType]) {
        guard let function = fastMethods[classFile.thisClass + "." + name] else { return }
        var types: [String] = [], values: [String] = []
        for (i, type) in parameters.enumerated() {
            let llvm = type == .int ? "i32" : type == .long ? "i64" : "ptr"
            types.append(llvm)
            values.append("\(llvm) %p\(i)")
        }
        declares.insert("declare ptr @\(function)(\(types.joined(separator: ", ")))")
        let done = fresh("%fst"), isDone = fresh("%fst")
        emit("  \(done) = call ptr @\(function)(\(values.joined(separator: ", ")))")
        emit("  \(isDone) = icmp ne ptr \(done), null")
        emit("  br i1 \(isDone), label %fast_done, label %fast_body")
        emit("fast_done:")
        emit("  ret ptr \(done)")
        emit("fast_body:")
    }
}
