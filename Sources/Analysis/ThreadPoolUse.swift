import ClassFile

/// References to `ForkJoinPool` that do not need one. Formatting a number
/// can multiply big ones, which makes a `ForkJoinTask` and runs it at once, and
/// a thread that waits for a condition asks the pool for another worker in case
/// it is one itself. The image holds the pool only if something else uses it.
/// Without it, codegen treats the first as unreachable and the second as a loop
/// in the runtime.
enum ThreadPoolUse {
    case task, managedBlock

    static let pool = "java/util/concurrent/ForkJoinPool"
    static let blocker = "java/util/concurrent/ForkJoinPool$ManagedBlocker"
    private static let taskClass = "java/util/concurrent/ForkJoinTask"
    private static let multiplication = "java/math/BigInteger$RecursiveOp"

    static func isPool(_ name: String) -> Bool {
        name != blocker && isThreadPoolClass(name)
    }

    /// Whether objects of this class are tasks that can run in a pool.
    static func isTask(_ name: String, hierarchy: ClassHierarchy) -> Bool {
        !name.hasPrefix(multiplication) && hierarchy.superclassChain(of: name).dropFirst().contains(taskClass)
    }

    init?(_ insn: Instruction, in classFile: ClassFile, caller: MethodRef) {
        guard case .constantPool(let index) = insn.operand,
            let entry = try? classFile.pool.entry(at: index, source: caller.className)
        else { return nil }
        let owner: Int
        var name = ""
        switch entry {
        case .methodref(let index, let nameAndType):
            owner = index
            name = (try? classFile.pool.nameAndType(at: nameAndType, source: caller.className))?.0 ?? ""
        case .fieldref(let index, _): owner = index
        case .class: owner = index
        default: return nil
        }
        guard let ownerName = try? classFile.pool.className(at: owner, source: caller.className),
            Self.isPool(ownerName)
        else { return nil }
        if ownerName == Self.pool, name == "managedBlock" {
            self = .managedBlock
        } else if isTaskOutsidePool(caller: caller.className) {
            self = .task
        } else {
            return nil
        }
    }
}

/// `ForkJoinPool`, its workers and their nested classes.
public func isThreadPoolClass(_ name: String) -> Bool {
    ["java/util/concurrent/ForkJoinPool", "java/util/concurrent/ForkJoinWorkerThread"].contains {
        name == $0 || name.hasPrefix("\($0)$")
    }
}

/// Classes that name the pool without needing one.
public func isTaskOutsidePool(caller: String) -> Bool {
    caller.hasPrefix("java/math/BigInteger$RecursiveOp") || caller == "java/util/concurrent/ForkJoinTask"
        || caller.hasPrefix("java/util/concurrent/ForkJoinTask$")
}
