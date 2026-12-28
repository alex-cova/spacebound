import Analysis
import ClassFile
import Foundation

/// `ObjectStreamClass$FieldReflector` reads and writes the fields of objects
/// for object streams.
let fieldReflector = "java/io/ObjectStreamClass$FieldReflector"

extension ModuleGen {
    /// Tells the runtime what it cannot know of a class whose objects go to an
    /// object stream: the members that number a class without a
    /// `serialVersionUID`. The program may not have all of them.
    mutating func emitSerialForm(meta: String) {
        guard context.serialClasses.contains(classFile.thisClass) else { return }
        let isNumbered = classFile.fields.contains { $0.name == "serialVersionUID" && $0.accessFlags & 0x0018 == 0x0018 }
        var members = "null"
        var length = 0
        if !isNumbered {
            let bytes = serialMembers(of: classFile)
            let (label, size) = stringConstant(bytes, prefix: ".serial")
            members = constPtr(label, size)
            length = bytes.count
        }
        let hasInitializer = classFile.methods.contains { $0.name == "<clinit>" }
        emit("  call void @spacebound_register_serial_form(ptr @\(meta), ptr \(members), i32 \(length), "
            + "i32 \(hasInitializer ? 1 : 0))")
    }
}

let describeLambda = mangleMethod(
    className: lambdaWriter.className, name: lambdaWriter.name, descriptor: lambdaWriter.descriptor)

extension MethodEmitter {
    /// What a `SerializedLambda` says of this lambda, a line for each part and
    /// the types of the captured values last, or nil if nothing can write it.
    func serialForm(of site: LambdaSite) -> String? {
        let hierarchy = context.hierarchy
        guard context.writesLambdas,
            ([site.interfaceName] + site.markers).contains(where: {
                $0 == "java/io/Serializable" || hierarchy.orderedInterfaces(of: $0).contains("java/io/Serializable")
            })
        else { return nil }
        let named = site.namedImplementation
        // The JVM links the call of a private method of a class this way.
        let isInClass = (hierarchy.classes[named.owner]?.accessFlags ?? 0) & 0x0200 == 0
        let kind = named.kind == 7 && named.owner == classFile.thisClass && isInClass ? 5 : named.kind
        return ([
            classFile.thisClass, site.interfaceName, site.samName, site.samDescriptor, String(kind), named.owner,
            named.name, named.descriptor, site.instantiatedDescriptor,
        ] + site.captureDescriptors).joined(separator: "\n")
    }
}

/// What the Java Object Serialization Specification hashes to number a class.
func serialMembers(of file: ClassFile) -> [UInt8] {
    var data: [UInt8] = []
    func put(_ number: UInt16) {
        for shift in [24, 16, 8, 0] { data.append(UInt8(truncatingIfNeeded: UInt32(number) >> UInt32(shift))) }
    }
    func put(_ text: String) {
        let bytes = modifiedUTF8(text)
        data += [UInt8(truncatingIfNeeded: bytes.count >> 8), UInt8(truncatingIfNeeded: bytes.count)] + bytes
    }
    func isBefore(_ a: String, _ b: String) -> Bool { a.utf16.lexicographicallyPrecedes(b.utf16) }

    put(withDots(file.thisClass))
    put((file.nesting?.accessFlags ?? file.accessFlags) & 0x0611)
    for interface in file.interfaces.map(withDots).sorted(by: isBefore) { put(interface) }
    for field in file.fields.sorted(by: { isBefore($0.name, $1.name) })
    where field.accessFlags & 0x0002 == 0 || field.accessFlags & 0x0088 == 0 {
        put(field.name)
        put(field.accessFlags & 0x00DF)
        put(field.descriptor)
    }
    if file.methods.contains(where: { $0.name == "<clinit>" }) {
        put("<clinit>")
        put(0x0008)
        put("()V")
    }
    // The constructors come first, and the private ones do not count.
    let methods = file.reflectedMethods.filter { $0.accessFlags & 0x0002 == 0 }
    let constructors = methods.filter { $0.name == "<init>" }.sorted { isBefore($0.descriptor, $1.descriptor) }
    let others = methods.filter { $0.name != "<init>" }.sorted {
        $0.name == $1.name ? isBefore($0.descriptor, $1.descriptor) : isBefore($0.name, $1.name)
    }
    for method in constructors + others {
        put(method.name)
        put(method.accessFlags & 0x0D3F)
        put(withDots(method.descriptor))
    }
    return data
}

private func withDots(_ name: String) -> String { name.replacingOccurrences(of: "/", with: ".") }

/// The encoding of `DataOutput.writeUTF`.
private func modifiedUTF8(_ text: String) -> [UInt8] {
    text.utf16.flatMap { unit -> [UInt8] in
        switch unit {
        case 0x0001 ... 0x007F: return [UInt8(unit)]
        case 0x0000, 0x0080 ... 0x07FF: return [UInt8(0xC0 | unit >> 6), UInt8(0x80 | unit & 0x3F)]
        default: return [UInt8(0xE0 | unit >> 12), UInt8(0x80 | unit >> 6 & 0x3F), UInt8(0x80 | unit & 0x3F)]
        }
    }
}
