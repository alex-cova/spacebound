import ClassFile

/// Something that the code of one module read about the rest of the program.
/// A later build may reuse the module only if all of it still has the same
/// answers.
public enum Fact: Hashable, Sendable {
    /// A class by name: its shape, or that there is none.
    case type(String)
    /// What the program does with one method: whether it is compiled, needed
    /// and reached through a table.
    case method(owner: String, name: String, descriptor: String)
    /// The number of a signature in the vtables.
    case slot(name: String, descriptor: String)
    /// How long a vtable is where signatures do not share numbers.
    case slotCount
    /// Whether a class below this one declares the method.
    case overridden(owner: String, name: String, descriptor: String)
    /// Whether a class of the program has its own version of a method of
    /// `Thread`.
    case threadOverride(name: String, descriptor: String)
    /// What can be inlined of a method, by its symbol.
    case inline(String)
    /// The classes whose names start with this.
    case names(String)

    /// One line without tabs, for the index.
    public var encoded: String {
        let fields: [String]
        switch self {
        case .type(let name): fields = ["t", name]
        case .method(let owner, let name, let descriptor): fields = ["m", owner, name, descriptor]
        case .slot(let name, let descriptor): fields = ["s", name, descriptor]
        case .slotCount: fields = ["c"]
        case .overridden(let owner, let name, let descriptor): fields = ["o", owner, name, descriptor]
        case .threadOverride(let name, let descriptor): fields = ["h", name, descriptor]
        case .inline(let symbol): fields = ["i", symbol]
        case .names(let prefix): fields = ["n", prefix]
        }
        return fields.joined(separator: "\u{1}")
    }

    public init?(encoded: String) {
        let fields = encoded.utf8.split(separator: 1, omittingEmptySubsequences: false)
            .map { String(Substring($0)) }
        switch (fields.first, fields.count) {
        case ("t", 2): self = .type(fields[1])
        case ("m", 4): self = .method(owner: fields[1], name: fields[2], descriptor: fields[3])
        case ("s", 3): self = .slot(name: fields[1], descriptor: fields[2])
        case ("c", 1): self = .slotCount
        case ("o", 4): self = .overridden(owner: fields[1], name: fields[2], descriptor: fields[3])
        case ("h", 3): self = .threadOverride(name: fields[1], descriptor: fields[2])
        case ("i", 2): self = .inline(fields[1])
        case ("n", 2): self = .names(fields[1])
        default: return nil
        }
    }
}

extension Fact: CustomStringConvertible {
    public var description: String {
        switch self {
        case .type(let name): return "class \(name)"
        case .method(let owner, let name, let descriptor): return "method \(owner).\(name)\(descriptor)"
        case .slot(let name, let descriptor): return "vtable number of \(name)\(descriptor)"
        case .slotCount: return "vtable length"
        case .overridden(let owner, let name, let descriptor): return "overriders of \(owner).\(name)\(descriptor)"
        case .threadOverride(let name, let descriptor): return "overriders of Thread.\(name)\(descriptor)"
        case .inline(let symbol): return "inlined \(symbol)"
        case .names(let prefix): return "classes named \(prefix)*"
        }
    }
}

/// The facts that one module read. Each module is generated on one thread and
/// has a recorder of its own.
public final class FactRecorder: @unchecked Sendable {
    public private(set) var facts: Set<Fact> = []

    public init() {}

    public func note(_ fact: Fact) {
        facts.insert(fact)
    }
}

/// The loaded classes by name. A lookup is recorded, also of a class that is
/// not there. Going through all of them records nothing, so code generation
/// may only do that for what it has a `Fact` of its own for.
public struct ClassTable: Sendable {
    var files: [String: ClassFile]
    var recorder: FactRecorder?

    public init(_ files: [String: ClassFile]) {
        self.files = files
    }

    public subscript(name: String) -> ClassFile? {
        recorder?.note(.type(name))
        return files[name]
    }

    /// Every loaded class, unrecorded.
    public var all: [String: ClassFile] { files }

    /// Note a class that is read by another way, such as from a memo.
    public func note(_ name: String) {
        recorder?.note(.type(name))
    }
}
