/// `new` without a call, for the case that `sb_gc_alloc` handles without one:
/// the thread still has cells of the size in its run (`runtime/sb_gc.h`).
///
/// The runtime puts the address of the thread's runs of objects into its TLS
/// block, and leaves it null where every allocation has to reach the runtime:
/// with `SPACEBOUND_MAX_HEAP`, with `SPACEBOUND_GC_STRESS` and on a thread
/// that the collector doesn't know. Then, and when the run is used up, this
/// calls the runtime as `new` does otherwise, which is where memory comes from, the thread
/// stops for a collection and `OutOfMemoryError` is thrown.
///
/// There is no safepoint between taking a cell and storing its class, so the
/// collector sees neither half of it. The cells of a run are zeroed.
enum InlineAllocation {
    /// The smallest entries of `sb_gc_sizes`. A test compares them.
    static let cellSizes = [16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 208, 224, 240, 256]
    /// The slow path, under a name that says which layout of the TLS block, of
    /// a run and of the size classes the code around the call has. Code built
    /// this way then cannot link with a runtime that lacks it, which would
    /// have the code read beyond its TLS block. A change of the layout needs a
    /// new name here and in the runtime.
    static let slowPath = "spacebound_alloc_inline_v1"
    /// `offsetof(spacebound_tls_block_t, alloc_runs)`.
    static let runsOffset = 16
    /// `sizeof(sb_gc_run_t)`: the next cell and the end of the run.
    static let runSize = 16

    /// The size class of an object of `size` bytes, if it is one of these.
    static func sizeClass(_ size: Int) -> Int? {
        cellSizes.firstIndex { $0 >= size }
    }
}

extension MethodEmitter {
    /// Leaves in the returned value a zeroed object of `size` bytes whose class
    /// is `meta`, with the check for `OutOfMemoryError` done.
    mutating func emitInlineAllocation(size: Int, sizeClass: Int, meta: String, at offset: Int) -> String {
        let at = fresh("%runsat")
        let runs = fresh("%runs")
        let none = fresh("%noruns")
        let run = fresh("%run")
        let next = fresh("%next")
        let endAt = fresh("%endat")
        let end = fresh("%end")
        let full = fresh("%full")
        let bump = fresh("%bump")
        let slow = fresh("%s")
        let mem = fresh("%m")
        let tryRun = fresh("%TryRun")
        let fast = fresh("%Fast")
        let call = fresh("%AllocSlow")
        let called = fresh("%Allocated")
        let join = fresh("%Alloc")

        emit("  \(at) = getelementptr i8, ptr %sb.tls, i64 \(InlineAllocation.runsOffset)")
        emit("  \(runs) = load ptr, ptr \(at)")
        emit("  \(none) = icmp eq ptr \(runs), null")
        emit("  br i1 \(none), label \(call), label \(tryRun)")
        emit("\(tryRun.dropFirst()):")
        emit("  \(run) = getelementptr i8, ptr \(runs), i64 \(sizeClass * InlineAllocation.runSize)")
        emit("  \(next) = load ptr, ptr \(run)")
        emit("  \(endAt) = getelementptr i8, ptr \(run), i64 8")
        emit("  \(end) = load ptr, ptr \(endAt)")
        emit("  \(full) = icmp eq ptr \(next), \(end)")
        emit("  br i1 \(full), label \(call), label \(fast)")
        emit("\(fast.dropFirst()):")
        emit("  \(bump) = getelementptr i8, ptr \(next), i64 \(InlineAllocation.cellSizes[sizeClass])")
        emit("  store ptr \(bump), ptr \(run)")
        emit("  store ptr \(meta), ptr \(next)")
        emit("  br label \(join)")
        emit("\(call.dropFirst()):")
        declares.insert("declare ptr @\(InlineAllocation.slowPath)(i64)")
        emit("  \(slow) = call ptr @\(InlineAllocation.slowPath)(i64 \(size)) cold")
        emit("  store ptr \(meta), ptr \(slow)")
        emitPendingCheck(at: offset)
        // The check ends in a block of its own. This one has a known name.
        emit("  br label \(called)")
        emit("\(called.dropFirst()):")
        emit("  br label \(join)")
        emit("\(join.dropFirst()):")
        emit("  \(mem) = phi ptr [ \(next), \(fast) ], [ \(slow), \(called) ]")
        return mem
    }
}
