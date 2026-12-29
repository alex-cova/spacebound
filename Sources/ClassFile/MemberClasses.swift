import Hashing
import Foundation

/// The members of a class of the JDK that the runtime has in C. A program that
/// asks a class for its members gets one of these for each such class: the
/// class file of the JDK without its code, under another name. The runtime
/// reads the name, and describes the members as those of the class of the JDK.
/// See `CallClass` for the ones that reflection can call.
public enum MemberClass {
    /// Before the name of the class whose members it lists.
    public static let prefix = "spacebound/members/"

    public static func contains(_ name: String) -> Bool { name.hasPrefix(prefix) }

    public static func make(of target: ClassFile) -> ClassFile {
        let methods = target.reflectedMethods.map {
            MethodInfo(
                accessFlags: $0.accessFlags, name: $0.name, descriptor: $0.descriptor, attributes: $0.attributes, code: nil)
        }
        var digest = SHA256.Digest()
        for part in [prefix, target.sourceDigest ?? ""] { Array(part.utf8).withUnsafeBytes { digest.update($0) } }
        return ClassFile(
            minorVersion: 0, majorVersion: 61, accessFlags: target.accessFlags & ~0x0600,
            thisClass: prefix + target.thisClass, superClass: "java/lang/Object", interfaces: [], fields: target.fields,
            methods: methods, attributes: target.attributes, pool: target.pool, bootstrapMethods: [],
            sourceDigest: digest.finalize())
    }
}
