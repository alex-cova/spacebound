import Analysis
import ClassFile

let forkJoinPool = "java/util/concurrent/ForkJoinPool"

/// `CompletableFuture` on a machine with one processor: with no common pool,
/// it starts a thread for each task.
func threadPoolCallerFunction(caller: String, owner: String, name: String) -> String? {
    guard owner == forkJoinPool, caller.hasPrefix("java/util/concurrent/CompletableFuture") else { return nil }
    switch name {
    case "getCommonPoolParallelism": return "spacebound_no_pool_parallelism"
    case "commonPool": return "spacebound_no_pool"
    case "helpAsyncBlocker": return "spacebound_no_pool_help"
    default: return nil
    }
}

/// `ForkJoinPool.managedBlock` outside a pool.
func isManagedBlock(owner: String, name: String) -> Bool {
    owner == forkJoinPool && name == "managedBlock"
}

extension MethodEmitter {
    /// See `isManagedBlock`.
    mutating func emitManagedBlock(depth: inout Int, offset: Int) throws {
        let blocker = try popReceiverNonNull(depth: &depth, offset: offset)
        declares.insert("declare void @spacebound_managed_block(ptr, i32, i32)")
        syncLine(at: offset)
        emit(
            "  call void @spacebound_managed_block(ptr \(blocker), i32 \(callbackSlot("isReleasable", "()Z")), i32 \(callbackSlot("block", "()Z")))"
        )
        emitPendingCheck(at: offset)
    }
}
