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
/// this needs the interfaces of every class.
///
/// `reservedCount` prefixes the table with precompiled libraries' slots.
/// Those slots must keep the exact numbers the archives were compiled with,
/// so they are pinned at `0 ..< reservedCount` and every signature added for
/// this build is packed above them.
public func sharedVtableNumbers(
    slots: [(name: String, descriptor: String)], hierarchy: ClassHierarchy,
    reservedCount: Int = 0, pinnedNumbers: [String: Int] = [:]
) -> [String: Int] {
    let keys = Set(slots.map { "\($0.name)\n\($0.descriptor)" })
    var numbers: [String: Int] = [:]
    var next: Int
    if pinnedNumbers.isEmpty {
        let pinned = min(max(0, reservedCount), slots.count)
        for index in 0 ..< pinned {
            let slot = slots[index]
            numbers["\(slot.name)\n\(slot.descriptor)"] = index
        }
        next = pinned
    } else {
        // A dependency pack recorded a compact numbering for its archives.
        // Keep every recorded number exactly and place all new signatures
        // above the highest one.
        for (key, index) in pinnedNumbers where keys.contains(key) {
            numbers[key] = index
        }
        next = (numbers.values.max() ?? -1) + 1
    }
    for key in universalSignatures where keys.contains(key) && numbers[key] == nil {
        numbers[key] = next
        next += 1
    }
    let base = next

    var groups: [[String]] = []
    for (name, classFile) in hierarchy.classes.all.sorted(by: { $0.key < $1.key }) {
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
        numbers[key] = base + word * 64 + bit
    }
    return numbers
}

extension CodegenContext {
    /// The entry that a call of a method reads, which `owner` declares.
    func vtableIndex(ofMethodIn owner: String, name: String, descriptor: String) -> Int? {
        slotNumber(name: slotName(ofMethodIn: owner, name: name, descriptor: descriptor), descriptor: descriptor)
    }

    /// The name in the signature of that entry.
    func slotName(ofMethodIn owner: String, name: String, descriptor: String) -> String {
        if let method = hierarchy.classes[owner]?.methods.first(where: { $0.name == name && $0.descriptor == descriptor }),
            isPackagePrivate(method)
        {
            let slot = packageSlotName(of: owner, method: name)
            if slotNumber(name: slot, descriptor: descriptor) != nil { return slot }
        }
        return name
    }

    /// What Java code gives an entry of the table of a class.
    enum TableMethod {
        case method(MethodRef)
        /// The function that calls a native method, which the class declares.
        case native(MethodInfo, owner: String)
    }

    /// The method that an object of exactly this class has for an entry, or
    /// nil for a default of the runtime or none. It can be one that the
    /// program left out.
    func tableMethod(of className: String, name: String, descriptor: String) -> TableMethod? {
        if let slot = packageSlot(name) {
            guard let target = hierarchy.packageMethod(
                in: className, package: slot.package, name: slot.method, descriptor: descriptor),
                target.className != threadOwner,
                target.method.code != nil || libImplements(
                    className: target.className, accessFlags: target.method.accessFlags, libs: libs)
            else { return nil }
            return .method(MethodRef(className: target.className, name: slot.method, descriptor: descriptor))
        }
        var current: String? = className
        // The runtime has the methods of `Object` and `Thread`.
        while let cls = current, cls != "java/lang/Object", cls != threadOwner {
            guard let file = hierarchy.classes[cls] else { break }
            if let method = file.methods.first(where: {
                $0.name == name && $0.descriptor == descriptor
                    && $0.accessFlags & 0x0008 == 0 && $0.accessFlags & 0x0002 == 0
            }) {
                if needsNativeCaller(method, of: cls) { return .native(method, owner: cls) }
                // An abstract or native declaration overrides any default.
                guard method.code != nil || libImplements(className: cls, accessFlags: method.accessFlags, libs: libs),
                    !isThrowableBody(owner: cls, name: name, descriptor: descriptor)
                else { return nil }
                return .method(MethodRef(className: cls, name: name, descriptor: descriptor))
            }
            current = file.superClass
        }
        return interfaceDefaultProvider(
            hierarchy: hierarchy, start: className, name: name, descriptor: descriptor, libs: libs
        ).map { .method(MethodRef(className: $0.className, name: name, descriptor: descriptor)) }
    }

    /// The entries of a vtable: `implementation` for the signatures that
    /// objects of the class have, and a trap elsewhere.
    func vtableEntries(
        signatures: [(name: String, descriptor: String)],
        implementation: (_ name: String, _ descriptor: String) -> String?
    ) -> [String] {
        var entries: [Int: String] = [:]
        for (name, descriptor) in signatures {
            guard let number = slotNumber(name: name, descriptor: descriptor), entries[number] == nil else { continue }
            entries[number] = implementation(name, descriptor) ?? "@spacebound_trap_abstract"
        }
        for key in universalSignatures {
            let parts = key.split(separator: "\n")
            guard let number = slotNumber(name: String(parts[0]), descriptor: String(parts[1])), entries[number] == nil
            else { continue }
            entries[number] =
                implementation(String(parts[0]), String(parts[1])) ?? "@spacebound_trap_abstract"
        }
        let count = sharesVtableNumbers ? (entries.keys.max() ?? -1) + 1 : slotCount
        return (0..<count).map { "ptr \(entries[$0] ?? "@spacebound_trap_abstract")" }
    }
}
