import Analysis

/// A call through a table, by what names it.
public struct VirtualSite: Hashable, Sendable {
    public let owner: String
    /// The name of the entry in the table.
    public let name: String
    public let descriptor: String
}

/// How the calls of the generated code reach their methods, for build
/// statistics. Nothing here changes the code.
public struct CallSiteCounts: Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        /// A call that can only reach one method by the rules of Java.
        case direct
        /// `invokevirtual` that nothing overrides.
        case devirtualized
        /// The receiver was made in the calling method.
        case devirtualizedReceiver = "devirtualized_receiver"
        case virtualTable = "virtual_table"
        /// Through the function that finds the method for any receiver.
        case interfaceDispatch = "interface_dispatch"
    }

    public private(set) var kinds: [Kind: Int] = [:]
    public private(set) var virtual: [VirtualSite: Int] = [:]

    public init() {}

    mutating func add(_ kind: Kind) { kinds[kind, default: 0] += 1 }
    mutating func add(_ site: VirtualSite) { virtual[site, default: 0] += 1 }

    public mutating func merge(_ other: CallSiteCounts) {
        kinds.merge(other.kinds, uniquingKeysWith: +)
        virtual.merge(other.virtual, uniquingKeysWith: +)
    }
}

extension CodegenContext {
    /// The calls through a table by how many classes of the program can be
    /// their receiver, which says what a guarded direct call could reach.
    /// `classes` are those that the program makes objects of. Lambdas, proxies
    /// and objects of the runtime have no class file and are not counted.
    ///
    /// `..._inlinable` are those of them whose one method has a body that
    /// other modules can inline, where a direct call saves the most.
    public func receiverCounts(of sites: [VirtualSite: Int], classes: Set<String>) -> [String: Int] {
        var below: [String: [String]] = [:]
        for name in classes {
            guard let file = hierarchy.classes[name], file.accessFlags & 0x0600 == 0 else { continue }
            for owner in Set(hierarchy.superclassChain(of: name) + hierarchy.allInterfaces(of: name) + [name]) {
                below[owner, default: []].append(name)
            }
        }
        var counts: [String: Int] = [:]
        var known: [VirtualSite: [String]] = [:]
        for (site, number) in sites {
            let categories = known[site] ?? {
                func inlinable(_ receiver: String) -> Bool {
                    guard case .method(let ref) = tableMethod(of: receiver, name: site.name, descriptor: site.descriptor)
                    else { return false }
                    let symbol = mangleMethod(className: ref.className, name: ref.name, descriptor: ref.descriptor)
                    return inlineBodies[symbol]?.isEmpty == false
                }
                let receivers = below[site.owner] ?? []
                guard let first = receivers.first else { return ["no_class"] }
                if receivers.count == 1 { return inlinable(first) ? ["one_class", "one_class_inlinable"] : ["one_class"] }
                var targets = Set<MethodRef>()
                for receiver in receivers {
                    guard case .method(let ref) = tableMethod(of: receiver, name: site.name, descriptor: site.descriptor)
                    else { return ["many_methods"] }
                    targets.insert(ref)
                    if targets.count > 1 { return ["many_methods"] }
                }
                let one = "many_classes_one_method"
                return inlinable(first) ? [one, one + "_inlinable"] : [one]
            }()
            known[site] = categories
            for category in categories { counts[category, default: 0] += number }
        }
        return counts
    }
}
