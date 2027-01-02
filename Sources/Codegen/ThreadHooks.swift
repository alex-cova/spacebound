import Analysis
import ClassFile

/// Bytes at the start of a thread object that belong to the runtime. The fields
/// of a class that extends `Thread` follow. The runtime checks that its own
/// part fits.
let threadObjectSize = 512

/// True for a class that extends `Thread`, but not for `Thread` itself.
func extendsThread(_ name: String, hierarchy: ClassHierarchy) -> Bool {
    name != threadOwner && hierarchy.superclassChain(of: name).contains(threadOwner)
}

/// Methods of `Thread` that are one call to a runtime function with the same
/// arguments. A class that extends `Thread` has them in its vtable, unless it
/// overrides them.
func threadFunction(name: String, descriptor: String) -> String? {
    switch (name, descriptor) {
    case ("<init>", "()V"): return "spacebound_thread_init"
    case ("<init>", "(Ljava/lang/String;)V"): return "spacebound_thread_init_name"
    case ("<init>", "(Ljava/lang/Runnable;)V"): return "spacebound_thread_init_task"
    case ("<init>", "(Ljava/lang/Runnable;Ljava/lang/String;)V"): return "spacebound_thread_init_task_name"
    case ("<init>", "(Ljava/lang/ThreadGroup;Ljava/lang/String;)V"): return "spacebound_thread_init_group_name"
    case ("<init>", "(Ljava/lang/ThreadGroup;Ljava/lang/Runnable;)V"): return "spacebound_thread_init_group_task"
    case ("<init>", "(Ljava/lang/ThreadGroup;Ljava/lang/Runnable;Ljava/lang/String;)V"):
        return "spacebound_thread_init_group_task_name"
    case ("<init>", "(Ljava/lang/ThreadGroup;Ljava/lang/Runnable;Ljava/lang/String;J)V"):
        return "spacebound_thread_init_group_stack"
    case ("<init>", "(Ljava/lang/ThreadGroup;Ljava/lang/Runnable;Ljava/lang/String;JZ)V"):
        return "spacebound_thread_init_group"
    case ("<init>", "(Ljava/lang/ThreadGroup;Ljava/lang/String;ILjava/lang/Runnable;JLjava/security/AccessControlContext;)V"):
        return "spacebound_thread_init_builder"
    // The same from JDK 24 on, which has no access control contexts.
    case ("<init>", "(Ljava/lang/ThreadGroup;Ljava/lang/String;ILjava/lang/Runnable;J)V"):
        return "spacebound_thread_init_characteristics"
    case ("run", "()V"): return "spacebound_thread_run"
    case ("start", "()V"): return "spacebound_thread_start"
    case ("join", "(J)V"): return "spacebound_thread_join_millis"
    case ("interrupt", "()V"): return "spacebound_thread_interrupt"
    // The JDK refuses all three since release 20.
    case ("stop", "()V"), ("suspend", "()V"), ("resume", "()V"): return "spacebound_thread_unsupported"
    case ("isInterrupted", "()Z"): return "spacebound_thread_is_interrupted"
    case ("getId", "()J"), ("threadId", "()J"): return "spacebound_thread_id"
    case ("getContextClassLoader", "()Ljava/lang/ClassLoader;"): return "spacebound_thread_context_class_loader"
    case ("setContextClassLoader", "(Ljava/lang/ClassLoader;)V"):
        return "spacebound_thread_set_context_class_loader"
    case ("setName", "(Ljava/lang/String;)V"): return "spacebound_thread_set_name"
    case ("setDaemon", "(Z)V"): return "spacebound_thread_set_daemon"
    case ("isDaemon", "()Z"): return "spacebound_thread_is_daemon"
    case ("setPriority", "(I)V"): return "spacebound_thread_set_priority"
    case ("getPriority", "()I"): return "spacebound_thread_priority"
    case ("toString", "()Ljava/lang/String;"): return "spacebound_object_tostring"
    case ("setUncaughtExceptionHandler", "(Ljava/lang/Thread$UncaughtExceptionHandler;)V"):
        return "spacebound_thread_set_handler"
    case ("getUncaughtExceptionHandler", "()Ljava/lang/Thread$UncaughtExceptionHandler;"):
        return "spacebound_thread_handler"
    default: return nil
    }
}

private func isStripedCounter(_ name: String) -> Bool {
    ["Striped64", "LongAdder", "DoubleAdder", "LongAccumulator", "DoubleAccumulator"]
        .contains { name == "java/util/concurrent/atomic/\($0)" }
}

func threadStaticFunction(owner: String, name: String) -> String? {
    switch (owner, name) {
    case (threadOwner, "setDefaultUncaughtExceptionHandler"): return "spacebound_thread_set_default_handler"
    case (threadOwner, "getDefaultUncaughtExceptionHandler"): return "spacebound_thread_default_handler"
    case (threadOwner, "sleep0"): return "spacebound_thread_sleep"
    // `LongAdder` spreads its count by the same number as `ConcurrentHashMap`.
    case (_, "getProbe") where isStripedCounter(owner): return "spacebound_thread_probe"
    case (_, "advanceProbe") where isStripedCounter(owner): return "spacebound_thread_probe_advance"
    default: return nil
    }
}

/// Runtime function for a vtable slot that `Thread` provides.
func threadDefault(of className: String, name: String, descriptor: String, hierarchy: ClassHierarchy) -> String? {
    guard extendsThread(className, hierarchy: hierarchy) else { return nil }
    return threadFunction(name: name, descriptor: descriptor)
}

/// `CodegenContext.isOverriddenThreadMethod`, which records that it was asked.
func hasThreadOverride(name: String, descriptor: String, hierarchy: ClassHierarchy) -> Bool {
    name != "<init>" && threadFunction(name: name, descriptor: descriptor) != nil
        && hierarchy.classes.all.contains { className, file in
            file.superClass != nil
                && file.methods.contains { $0.name == name && $0.descriptor == descriptor && $0.accessFlags & 0x0008 == 0 }
                && extendsThread(className, hierarchy: hierarchy)
        }
}

extension MethodEmitter {
    /// A call of a method that `Thread` declares, on a receiver whose class can
    /// override it. `Thread` itself has no vtable.
    mutating func emitThreadCall(
        insn: Instruction, name: String, descriptor: String, parsed: ParsedMethodDescriptor, depth: inout Int
    ) throws {
        let position = depth - parsed.parameters.count - 1
        guard position >= 0 else { throw fail("operand stack underflow", at: insn.offset) }
        let raw = fresh("%thr")
        emit("  \(raw) = load i64, ptr \(slot(position))")
        let receiver = try emitNullCheck(raw, offset: insn.offset, message: invokeNullMessage(at: insn.offset))
        let meta = fresh("%thm")
        emit("  \(meta) = load ptr, ptr \(receiver)")
        let isPlain = fresh("%thp")
        emit("  \(isPlain) = icmp eq ptr \(meta), @spacebound_Thread_class")
        let plain = fresh("%ThPlain")
        let other = fresh("%ThOther")
        let join = fresh("%ThJoin")
        emit("  br i1 \(isPlain), label \(plain), label \(other)")
        emit("\(String(plain.dropFirst())):")
        var plainDepth = depth
        try emitPlatformHook(
            owner: threadOwner, name: name, descriptor: descriptor, parsed: parsed, isStatic: false,
            depth: &plainDepth, offset: insn.offset)
        emit("  br label \(join)")
        // Both branches leave the result in the same slot.
        emit("\(String(other.dropFirst())):")
        try emitVirtualCall(
            insn: insn, owner: threadOwner, name: name, descriptor: descriptor, parsed: parsed, depth: &depth)
        emit("  br label \(join)")
        emit("\(String(join.dropFirst())):")
    }
}
