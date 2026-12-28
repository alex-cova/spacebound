import ClassFile

/// The class behind object streams. A program that initializes it can write
/// and read objects.
/// Makes the `SerializedLambda` of a serializable lambda.
public let lambdaWriter = MethodRef(
    className: "java/lang/invoke/SerializedLambdas", name: "describe",
    descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;")
let objectStreamClass = "java/io/ObjectStreamClass"
private let serializable = "java/io/Serializable"
private let externalizable = "java/io/Externalizable"

/// The methods that object streams find by name.
public let serialMethods: Set<String> = [
    "writeObject", "readObject", "readObjectNoData", "writeReplace", "readResolve", lambdaReader,
]
/// `javac` adds this method to a class with serializable lambdas. It makes the
/// one that a `SerializedLambda` describes.
let lambdaReader = "$deserializeLambda$"

func isSerialMethod(_ method: MethodInfo) -> Bool {
    switch (method.name, method.descriptor) {
    case ("writeObject", "(Ljava/io/ObjectOutputStream;)V"), ("readObject", "(Ljava/io/ObjectInputStream;)V"),
        ("readObjectNoData", "()V"), ("writeReplace", "()Ljava/lang/Object;"), ("readResolve", "()Ljava/lang/Object;"):
        return method.accessFlags & 0x0408 == 0
    default: return false
    }
}

/// What object streams need of a class, or nil if they cannot write its
/// objects. An enum constant is written by its name.
struct SerialClass {
    /// Its own constructors, for a class whose objects are made with one.
    var constructors: ReachabilityHint?
    /// The first superclass that is not serializable. Otherwise its constructor
    /// runs.
    var parent: String?

    init?(_ name: String, hierarchy: ClassHierarchy) {
        guard let file = hierarchy.classes[name], file.accessFlags & 0x0200 == 0, file.superClass != "java/lang/Enum" else {
            return nil
        }
        func isSubtype(_ type: String, of parent: String) -> Bool {
            ancestors(of: type, in: hierarchy).contains(parent)
        }
        guard isSubtype(name, of: serializable) || isSubtype(name, of: externalizable) else { return nil }
        // A variable handle has none, and the runtime does not write its description.
        if name.hasPrefix("java/lang/invoke/"), !["MethodType", "SerializedLambda"].contains(name.dropFirst(17)) {
            return nil
        }
        var hint = ReachabilityHint(type: name)
        if file.superClass == "java/lang/Record" {
            hint.allConstructors = true
            constructors = hint
            return
        }
        if isSubtype(name, of: externalizable) {
            hint.methods = [.init(name: "<init>", parameters: "()")]
            constructors = hint
            return
        }
        var current = file.superClass
        while let next = current, isSubtype(next, of: serializable) {
            guard let parent = hierarchy.classes[next] else {
                guard next == "java/lang/Number" || isSubtype(next, of: "java/lang/Throwable") else { return nil }
                current = nil
                break
            }
            current = parent.superClass
        }
        parent = current
    }
}
