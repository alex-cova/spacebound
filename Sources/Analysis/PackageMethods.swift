import ClassFile

// A package-private method is only overridden from its own package (JVMS
// 5.4.5): a method with the same signature in a subclass of another package is
// a different one. Objects of that subclass have both, so the package-private
// one gets an entry of its own in the tables of methods, whose name has the
// package in front. Almost no program has such a pair, and without one the
// signature alone is the entry, as for every other method.

/// An instance method that is not public, protected or private.
public func isPackagePrivate(_ method: MethodInfo) -> Bool {
    method.accessFlags & 0x000F == 0 && !method.name.hasPrefix("<")
}

public func packageName(of className: String) -> Substring {
    className[..<(className.lastIndex(of: "/") ?? className.startIndex)]
}

/// The name in the tables of a package-private method of `className`. No
/// method in a class file can have it.
public func packageSlotName(of className: String, method: String) -> String {
    "\(packageName(of: className))/.\(method)"
}

/// The parts of a name from `packageSlotName`.
public func packageSlot(_ name: String) -> (package: Substring, method: String)? {
    guard let slash = name.lastIndex(of: "/") else { return nil }
    return (name[..<slash], String(name[slash...].dropFirst(2)))
}

/// The package-private methods that need an entry of their own: one of a
/// subclass in another package has the same signature. Those of precompiled
/// `libraries` are left out, because their tables and calls are fixed already.
public func packageSlots(
    classes: [String: ClassFile], libraries: Set<String> = []
) -> [(name: String, descriptor: String)] {
    func key(_ method: MethodInfo) -> String { "\(method.name)\n\(method.descriptor)" }
    var owners: [String: Set<String>] = [:]
    for (name, classFile) in classes {
        for method in classFile.methods where isPackagePrivate(method) { owners[key(method), default: []].insert(name) }
    }
    var fixed = Set<String>()
    var found: [String: (name: String, descriptor: String)] = [:]
    for (name, classFile) in classes {
        for method in classFile.methods where method.accessFlags & 0x000A == 0 {
            guard let declaring = owners[key(method)] else { continue }
            if libraries.contains(name), isPackagePrivate(method) {
                fixed.insert(packageSlotName(of: name, method: key(method)))
            }
            var current = classFile.superClass
            while let owner = current, let ownerFile = classes[owner] {
                if declaring.contains(owner), packageName(of: owner) != packageName(of: name) {
                    found[packageSlotName(of: owner, method: key(method))] = (
                        packageSlotName(of: owner, method: method.name), method.descriptor)
                }
                current = ownerFile.superClass
            }
        }
    }
    return found.filter { !fixed.contains($0.key) }.sorted { $0.key < $1.key }.map(\.value)
}

extension ClassHierarchy {
    /// What an object of `className` runs for a call of the package-private
    /// method of `package`: the last method down the chain of superclasses
    /// that overrides it, itself or through a method that does.
    public func packageMethod(
        in className: String, package: Substring, name: String, descriptor: String
    ) -> (className: String, method: MethodInfo)? {
        var selected: (className: String, method: MethodInfo)?
        // Whether a class of any package overrides it now, and which packages do.
        var isOpen = false
        var packages: Set<Substring> = [package]
        for owner in superclassChain(of: className).reversed() {
            guard packages.contains(packageName(of: owner)) || isOpen,
                let method = classes[owner]?.methods.first(where: {
                    $0.name == name && $0.descriptor == descriptor && $0.accessFlags & 0x000A == 0
                })
            else { continue }
            selected = (owner, method)
            if isPackagePrivate(method) {
                packages.insert(packageName(of: owner))
            } else {
                isOpen = true
            }
        }
        return selected
    }
}
