import Analysis
import ClassFile

let forkJoinPool = "java/util/concurrent/ForkJoinPool"
private let workerFactory = "java/util/concurrent/ForkJoinPool$DefaultForkJoinWorkerThreadFactory"

/// `ForkJoinPool` counts pools in a static field that it reaches through
/// reflection and `Unsafe`. The field is a constant here, and so its address
/// is the offset from no object.
func isPoolCounterLookup(caller: String, owner: String, name: String) -> Bool {
    guard caller == forkJoinPool else { return false }
    return (owner, name) == ("java/lang/Class", "getDeclaredField")
        || owner == unsafeOwner && (name == "staticFieldBase" || name == "staticFieldOffset")
}

func threadPoolCallerFunction(caller: String, owner: String, name: String) -> String? {
    // See `Reachability.copiesThrowables`.
    if (caller, owner, name) == ("java/util/concurrent/ForkJoinTask", "java/lang/Class", "getConstructors") {
        return "spacebound_throwable_constructors"
    }
    return isPoolCounterLookup(caller: caller, owner: owner, name: name) ? "spacebound_pool_counter" : nil
}

/// Without a security manager, the factory makes its workers with fewer
/// permissions only on paper. `madeObject` makes the usual ones, and nothing
/// asks for the others.
func isWorkerWithPermissions(owner: String, name: String) -> Bool {
    owner == workerFactory && (name == "newRegularWithACC" || name == "newCommonWithACC")
}

/// There is no security manager to ask for permission.
func isUnimplementedPoolClass(caller: String, name: String) -> Bool {
    caller == forkJoinPool && ["java/lang/SecurityManager", "java/lang/RuntimePermission"].contains(name)
}

/// Threads of a pool start like others. Their container only helps thread
/// dumps and structured concurrency.
func threadPoolFunction(owner: String, name: String, descriptor: String) -> String? {
    switch (owner, name, descriptor) {
    case (threadContainer, "start", "(Ljava/lang/Thread;)V"): return "spacebound_container_start"
    case (threadContainer, "close", "()V"): return "spacebound_container_close"
    default: return nil
    }
}

let threadContainer = "jdk/internal/vm/SharedThreadContainer"

extension MethodEmitter {
    /// Whether this class is part of the pool that the image leaves out; see
    /// `ThreadPoolUse`.
    func isAbsentPool(_ name: String) -> Bool {
        isTaskOutsidePool(caller: classFile.thisClass) && isThreadPoolClass(name)
            && !context.hierarchy.isLoaded(name)
    }

    /// `ForkJoinPool.managedBlock` in an image without a pool.
    mutating func emitManagedBlock(depth: inout Int, offset: Int) throws {
        let blocker = try popReceiverNonNull(depth: &depth, offset: offset)
        declares.insert("declare void @spacebound_managed_block(ptr, i32, i32)")
        syncLine(at: offset)
        emit(
            "  call void @spacebound_managed_block(ptr \(blocker), i32 \(callbackSlot("isReleasable", "()Z")), i32 \(callbackSlot("block", "()Z")))"
        )
        emitPendingCheck(at: offset)
    }

    /// See `isPoolCounterLookup`.
    mutating func emitPoolCounterLookup(
        name: String, parsed: ParsedMethodDescriptor, depth: inout Int, offset: Int
    ) throws {
        for _ in 0...parsed.parameters.count { _ = try popSlot(depth: &depth) }
        guard name == "staticFieldOffset" else {
            pushPtr("null", depth: &depth)
            return
        }
        guard let field = classFile.fields.first(where: { $0.name == "poolIds" }), field.descriptor == "I" else {
            throw UnsupportedDiagnostic(
                context: methodContext, offset: offset, message: "ForkJoinPool has no counter `poolIds`")
        }
        let global = mangleField(className: classFile.thisClass, name: field.name, descriptor: field.descriptor)
        if fieldGlobals[global] == nil { fieldGlobals[global] = "@\(global) = global i32 0" }
        let address = fresh("%pc")
        emit("  \(address) = ptrtoint ptr @\(global) to i64")
        emit("  store i64 \(address), ptr \(slot(depth))")
        depth += 1
    }
}
