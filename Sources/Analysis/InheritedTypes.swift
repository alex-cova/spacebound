import ClassFile

extension ClassHierarchy {
    /// Walk each inheritance edge with its own type environment. Method type
    /// parameters shadow class parameters of the same name.
    public func inheritedSignatures(of name: String) -> [MethodRef: GenericSignature] {
        var signatures: [MethodRef: GenericSignature] = [:]
        var visited = Set<String>()
        func visit(_ owner: String, bindings: [String: SignatureType]) {
            guard visited.insert(owner).inserted, let file = classes[owner] else { return }
            if owner != name, !bindings.isEmpty {
                for method in file.methods where method.name != "<init>" && method.name != "<clinit>" {
                    guard let signature = file.genericSignature(in: method.attributes, descriptor: method.descriptor)
                    else { continue }
                    let ref = MethodRef(className: owner, name: method.name, descriptor: method.descriptor)
                    signatures[ref] = signature.substituting(bindings)
                }
            }
            guard let parents = file.genericSupertypes else { return }
            for parent in parents.types {
                guard case .named(let type, let arguments, _) = parent,
                    let declaration = classes[type]?.genericSupertypes
                else { continue }
                visit(type, bindings: declaration.bindings(for: arguments.map { $0.substituting(bindings) }))
            }
        }
        visit(name, bindings: [:])
        return signatures
    }
}

extension GenericSignature {
    public var erasedMethodDescriptor: String? {
        guard let result = result?.erasedDescriptor else { return nil }
        let arguments = types.compactMap(\.erasedDescriptor)
        guard arguments.count == types.count else { return nil }
        return "(" + arguments.joined() + ")" + result
    }
}
