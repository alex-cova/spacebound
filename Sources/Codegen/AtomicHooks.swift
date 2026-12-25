/// Methods of the atomic classes, which are runtime classes over C11 atomics.
/// Every access is sequentially consistent, so the weaker ones (`lazySet`)
/// are too.
func atomicFunction(owner: String, name: String, descriptor: String) -> String? {
    switch owner {
    case "java/util/concurrent/atomic/AtomicBoolean":
        switch (name, descriptor) {
        case ("<init>", "()V"): return "spacebound_atomic_init_zero"
        case ("<init>", "(Z)V"), ("set", "(Z)V"), ("lazySet", "(Z)V"): return "spacebound_atomic_int_set"
        case ("get", "()Z"): return "spacebound_atomic_int_get"
        case ("getAndSet", "(Z)Z"): return "spacebound_atomic_int_swap"
        case ("compareAndSet", "(ZZ)Z"): return "spacebound_atomic_int_cas"
        case ("toString", "()Ljava/lang/String;"): return "spacebound_atomic_to_string"
        default: return nil
        }
    case "java/util/concurrent/atomic/AtomicInteger":
        switch (name, descriptor) {
        case ("set", "(I)V"), ("lazySet", "(I)V"): return "spacebound_atomic_int_set"
        case ("getAndSet", "(I)I"): return "spacebound_atomic_int_swap"
        case ("addAndGet", "(I)I"): return "spacebound_atomic_int_add"
        case ("getAndAdd", "(I)I"): return "spacebound_atomic_int_get_and_add"
        case ("decrementAndGet", "()I"): return "spacebound_atomic_int_dec"
        case ("getAndIncrement", "()I"): return "spacebound_atomic_int_get_and_inc"
        case ("getAndDecrement", "()I"): return "spacebound_atomic_int_get_and_dec"
        case ("intValue", "()I"): return "spacebound_atomic_int_get"
        case ("toString", "()Ljava/lang/String;"): return "spacebound_atomic_to_string"
        default: return nil
        }
    case "java/util/concurrent/atomic/AtomicLong":
        switch (name, descriptor) {
        case ("<init>", "()V"): return "spacebound_atomic_init_zero"
        case ("set", "(J)V"), ("lazySet", "(J)V"): return "spacebound_atomic_long_set"
        case ("getAndSet", "(J)J"): return "spacebound_atomic_long_swap"
        case ("getAndAdd", "(J)J"): return "spacebound_atomic_long_get_and_add"
        case ("incrementAndGet", "()J"): return "spacebound_atomic_long_inc"
        case ("decrementAndGet", "()J"): return "spacebound_atomic_long_dec"
        case ("getAndIncrement", "()J"): return "spacebound_atomic_long_get_and_inc"
        case ("getAndDecrement", "()J"): return "spacebound_atomic_long_get_and_dec"
        case ("longValue", "()J"): return "spacebound_atomic_long_get"
        case ("toString", "()Ljava/lang/String;"): return "spacebound_atomic_to_string"
        default: return nil
        }
    case "java/util/concurrent/atomic/AtomicReference":
        switch (name, descriptor) {
        case ("lazySet", "(Ljava/lang/Object;)V"): return "spacebound_atomic_ref_init"
        case ("getAndSet", "(Ljava/lang/Object;)Ljava/lang/Object;"): return "spacebound_atomic_ref_swap"
        case ("toString", "()Ljava/lang/String;"): return "spacebound_atomic_to_string"
        default: return nil
        }
    default: return nil
    }
}

/// Atomic functions the module prelude declares.
let declaredAtomicFunctions: Set<String> = [
    "spacebound_atomic_int_get", "spacebound_atomic_int_cas", "spacebound_atomic_long_get",
    "spacebound_atomic_ref_init",
]

/// The runtime makes these objects. The methods it has no function for run as
/// JDK bytecode on the same object: its value is where the JDK's field is.
func isRuntimeAtomic(_ owner: String) -> Bool {
    ["AtomicBoolean", "AtomicInteger", "AtomicLong", "AtomicReference"]
        .contains { owner == "java/util/concurrent/atomic/\($0)" }
}
