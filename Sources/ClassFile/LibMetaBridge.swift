import Library

/// A `ClassFile` view of library metadata: hierarchy, member lists, and
/// field descriptors are real; there is no bytecode (`code` is nil), so
/// analysis and codegen never touch these — resolution, field layout,
/// clinit detection, and vtable numbering do.
public func syntheticClassFile(from meta: LibClassMeta) -> ClassFile {
    ClassFile(
        minorVersion: 0, majorVersion: 0, accessFlags: meta.accessFlags,
        thisClass: meta.name, superClass: meta.superClass, interfaces: meta.interfaces,
        fields: meta.fields.map {
            FieldInfo(
                accessFlags: $0.accessFlags, name: $0.name, descriptor: $0.descriptor, attributes: [])
        },
        methods: (meta.methods + (meta.uncompiledMethods ?? [])).map {
            MethodInfo(
                accessFlags: $0.accessFlags, name: $0.name, descriptor: $0.descriptor,
                attributes: [], code: nil)
        },
        attributes: [], pool: ConstantPool(entries: [nil]),
        bootstrapMethods: [])
}
