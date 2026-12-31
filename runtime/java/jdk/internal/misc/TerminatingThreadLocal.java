package jdk.internal.misc;

import java.util.Collection;
import java.util.Collections;
import java.util.IdentityHashMap;

/**
 * Tells thread locals that a thread ends. The whole class is Spacebound's: JDKs
 * declare <code>REGISTRY</code> with different types, so no class compiled once
 * can reach the field of each of them.
 */
public class TerminatingThreadLocal<T> extends CarrierThreadLocal<T> {
    private static final Runnable EXIT = TerminatingThreadLocal::threadTerminated;

    private static final CarrierThreadLocal<Collection<TerminatingThreadLocal<?>>> REGISTRY =
            new CarrierThreadLocal<>() {
                @Override
                protected Collection<TerminatingThreadLocal<?>> initialValue() {
                    return Collections.newSetFromMap(new IdentityHashMap<>(4));
                }
            };

    /** Runs the action when this thread ends. Every call gives the same one. */
    private static native void atExit(Runnable action);

    @Override
    public void set(T value) {
        super.set(value);
        register(this);
    }

    @Override
    public void remove() {
        REGISTRY.get().remove(this);
        super.remove();
    }

    /** What a thread local does with the value of a thread that ends. */
    protected void threadTerminated(T value) {}

    public static void threadTerminated() {
        for (TerminatingThreadLocal<?> local : REGISTRY.get()) {
            local.terminate();
        }
    }

    private void terminate() {
        threadTerminated(get());
    }

    public static void register(TerminatingThreadLocal<?> local) {
        Collection<TerminatingThreadLocal<?>> locals = REGISTRY.get();
        if (locals.isEmpty()) {
            atExit(EXIT);
        }
        locals.add(local);
    }
}
