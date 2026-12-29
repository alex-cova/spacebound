/// Where a class is declared, if that is inside another one.
public struct ClassNesting: Sendable {
    public enum Kind: Int, Sendable {
        case member, local, anonymous
    }

    public var kind: Kind
    public var accessFlags: UInt16
    public var enclosingClass: String?
    /// The method around a local or anonymous class. Null for one in an
    /// initializer.
    public var method: (name: String, descriptor: String)?
}

extension ClassFile {
    /// From the InnerClasses attribute, which names the class itself too, and
    /// the EnclosingMethod attribute.
    public var nesting: ClassNesting? {
        guard let inner = attributes.first(where: { $0.name == "InnerClasses" }) else { return nil }
        let bytes = [UInt8](inner.data)
        // count, then { inner_class, outer_class, inner_name, access_flags }
        for at in stride(from: 2, to: bytes.count - 7, by: 8)
        where (try? pool.className(at: index(bytes, at), source: thisClass)) == thisClass {
            let outer = index(bytes, at + 2)
            var nesting = ClassNesting(
                kind: outer != 0 ? .member : index(bytes, at + 4) != 0 ? .local : .anonymous,
                accessFlags: UInt16(index(bytes, at + 6)))
            if outer != 0 {
                nesting.enclosingClass = try? pool.className(at: outer, source: thisClass)
            }
            if let enclosing = attributes.first(where: { $0.name == "EnclosingMethod" }) {
                let bytes = [UInt8](enclosing.data)
                if bytes.count >= 4 {
                    nesting.kind = nesting.kind == .member ? .local : nesting.kind
                    nesting.enclosingClass = try? pool.className(at: index(bytes, 0), source: thisClass)
                    if index(bytes, 2) != 0 {
                        nesting.method = try? pool.nameAndType(at: index(bytes, 2), source: thisClass)
                    }
                }
            }
            return nesting
        }
        return nil
    }

    /// The member classes, in the order of the InnerClasses attribute, which
    /// is that of `Class.getDeclaredClasses`.
    public var memberClasses: [String] {
        guard let inner = attributes.first(where: { $0.name == "InnerClasses" }) else { return [] }
        let bytes = [UInt8](inner.data)
        return stride(from: 2, to: bytes.count - 7, by: 8).compactMap { at in
            let outer = index(bytes, at + 2)
            guard outer != 0, index(bytes, at + 4) != 0,
                (try? pool.className(at: outer, source: thisClass)) == thisClass
            else { return nil }
            return try? pool.className(at: index(bytes, at), source: thisClass)
        }
    }

    /// The classes that may extend a sealed class, none for any other.
    public var permittedSubclasses: [String] { classNames(in: "PermittedSubclasses") }

    /// The other classes of the nest of a host, none for any other class.
    public var nestMembers: [String] { classNames(in: "NestMembers") }

    private func classNames(in name: String) -> [String] {
        guard let names = attributes.first(where: { $0.name == name }) else { return [] }
        let bytes = [UInt8](names.data)
        return stride(from: 2, to: bytes.count - 1, by: 2).compactMap {
            try? pool.className(at: index(bytes, $0), source: thisClass)
        }
    }

    private func index(_ bytes: [UInt8], _ at: Int) -> Int { Int(bytes[at]) << 8 | Int(bytes[at + 1]) }
}
