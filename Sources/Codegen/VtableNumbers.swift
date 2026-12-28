import Analysis
import ClassFile

/// Signatures the runtime looks up on objects of any class.
private let universalSignatures: [String] = [
    "toString\n()Ljava/lang/String;", "equals\n(Ljava/lang/Object;)Z", "hashCode\n()I",
    "compareTo\n(Ljava/lang/Object;)I",
] + ThrowableMethod.allCases.filter { $0 != .toString }.map { "\($0.name)\n\($0.descriptor)" }

/// The signatures of the methods an object of the class can be called with:
/// those its superclasses and interfaces declare.
func dispatchedSignatures(of name: String, hierarchy: ClassHierarchy) -> [(name: String, descriptor: String)] {
    var seen = Set<String>()
    var out: [(name: String, descriptor: String)] = []
    let interfaces = hierarchy.allInterfaces(of: name).sorted()
    for owner in hierarchy.superclassChain(of: name) + interfaces {
        for method in hierarchy.classes[owner]?.methods ?? []
        where method.accessFlags & 0x000A == 0 && method.name != "<init>" && method.name != "<clinit>" {
            if seen.insert("\(method.name)\n\(method.descriptor)").inserted {
                out.append((method.name, method.descriptor))
            }
            if isPackagePrivate(method) {
                let slot = packageSlotName(of: owner, method: method.name)
                if seen.insert("\(slot)\n\(method.descriptor)").inserted { out.append((slot, method.descriptor)) }
            }
        }
    }
    return out
}

/// Numbers for `slots` in which two signatures share one when no class has
/// both. A table with a place for each signature of a large program would
/// have thousands of entries for every class, nearly all of them unused.
///
/// A call reads the entry of its signature without looking at the class, so
/// this needs the interfaces of every class: it is for programs built with
/// the JDK's classes and without precompiled libraries, whose tables have
/// numbers of their own.
public func sharedVtableNumbers(
    slots: [(name: String, descriptor: String)], hierarchy: ClassHierarchy
) -> [String: Int] {
    let keys = Set(slots.map { "\($0.name)\n\($0.descriptor)" })
    var numbers: [String: Int] = [:]
    for key in universalSignatures where keys.contains(key) { numbers[key] = numbers.count }
    let universal = numbers.count

    var groups: [[String]] = []
    for (name, classFile) in hierarchy.classes.sorted(by: { $0.key < $1.key }) {
        groups.append(dispatchedSignatures(of: name, hierarchy: hierarchy).map { "\($0.name)\n\($0.descriptor)" })
        for method in classFile.methods {
            for insn in method.code?.instructions ?? [] where insn.opcode == .invokedynamic {
                guard case .invokeDynamic(let index) = insn.operand,
                    case .site(let site) = parseLambdaMetafactory(classFile: classFile, invokeDynamicIndex: index)
                else { continue }
                let declared = ([site.interfaceName] + site.markers).flatMap {
                    dispatchedSignatures(of: $0, hierarchy: hierarchy)
                }
                // The class of the closure has the methods of its interfaces too.
                if !site.markers.isEmpty || !site.bridges.isEmpty || !declared.contains(where: { $0.name == site.samName && $0.descriptor == site.samDescriptor }) {
                    groups.append(
                        declared.map { "\($0.name)\n\($0.descriptor)" }
                            + ([site] + site.bridges).map { "\($0.samName)\n\($0.samDescriptor)" })
                }
            }
        }
    }

    var groupsOf: [String: [Int]] = [:]
    for (index, group) in groups.enumerated() {
        for key in group where keys.contains(key) && numbers[key] == nil { groupsOf[key, default: []].append(index) }
    }
    // The signatures of the most classes first, so that small classes have
    // small tables.
    let order = keys.filter { numbers[$0] == nil }.sorted {
        let (a, b) = (groupsOf[$0]?.count ?? 0, groupsOf[$1]?.count ?? 0)
        return a == b ? $0 < $1 : a > b
    }
    // A bit for each number that the group uses.
    var used = [[UInt64]](repeating: [], count: groups.count)
    for key in order {
        let members = groupsOf[key] ?? []
        var taken: [UInt64] = []
        for group in members {
            let bits = used[group]
            if bits.count > taken.count { taken += [UInt64](repeating: 0, count: bits.count - taken.count) }
            for word in bits.indices { taken[word] |= bits[word] }
        }
        let word = taken.firstIndex { $0 != .max } ?? taken.count
        let bit = word < taken.count ? (~taken[word]).trailingZeroBitCount : 0
        for group in members {
            while used[group].count <= word { used[group].append(0) }
            used[group][word] |= 1 << UInt64(bit)
        }
        numbers[key] = universal + word * 64 + bit
    }
    return numbers
}

extension CodegenContext {
    /// The entry that a call of a method reads, which `owner` declares.
    func vtableIndex(ofMethodIn owner: String, name: String, descriptor: String) -> Int? {
        if let method = hierarchy.classes[owner]?.methods.first(where: { $0.name == name && $0.descriptor == descriptor }),
            isPackagePrivate(method),
            let number = vtableIndex["\(packageSlotName(of: owner, method: name))\n\(descriptor)"]
        { return number }
        return vtableIndex["\(name)\n\(descriptor)"]
    }

    /// The entries of a vtable: `implementation` for the signatures that
    /// objects of the class have, and a trap elsewhere.
    func vtableEntries(
        signatures: [(name: String, descriptor: String)],
        implementation: (_ name: String, _ descriptor: String) -> String?
    ) -> [String] {
        var entries: [Int: String] = [:]
        for (name, descriptor) in signatures {
            guard let number = vtableIndex["\(name)\n\(descriptor)"], entries[number] == nil else { continue }
            entries[number] = implementation(name, descriptor) ?? "@spacebound_trap_abstract"
        }
        for key in universalSignatures {
            guard let number = vtableIndex[key], entries[number] == nil else { continue }
            let parts = key.split(separator: "\n")
            entries[number] =
                implementation(String(parts[0]), String(parts[1])) ?? "@spacebound_trap_abstract"
        }
        let count = sharesVtableNumbers ? (entries.keys.max() ?? -1) + 1 : vtableSlots.count
        return (0..<count).map { "ptr \(entries[$0] ?? "@spacebound_trap_abstract")" }
    }
}
