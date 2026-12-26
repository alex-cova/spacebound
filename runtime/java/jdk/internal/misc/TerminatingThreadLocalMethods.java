package jdk.internal.misc;

import java.util.Collection;

/** Methods of <code>TerminatingThreadLocal</code>, for the end of a thread. See the README of these sources. */
final class TerminatingThreadLocalMethods {
    private static final Runnable EXIT = TerminatingThreadLocal::threadTerminated;

    /** Runs the action when this thread ends. Every call gives the same one. */
    private static native void atExit(Runnable action);

    static void register(TerminatingThreadLocal<?> local) {
        Collection<TerminatingThreadLocal<?>> locals = TerminatingThreadLocal.REGISTRY.get();
        if (locals.isEmpty()) {
            atExit(EXIT);
        }
        locals.add(local);
    }
}
