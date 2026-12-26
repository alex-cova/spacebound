package java.lang;

import jdk.internal.vm.ThreadContainer;

/** Starts threads whose container wants to hear of their end. See the README of these sources. */
public final class ContainedThreads {
    private ContainedThreads() {}

    /** Has the thread run this at its end. */
    private static native void atExit(Thread thread, Runnable action);

    public static void start(Thread thread, ThreadContainer container) {
        if (thread.getState() != Thread.State.NEW) {
            throw new IllegalThreadStateException();
        }
        container.onStart(thread);
        boolean started = false;
        try {
            atExit(thread, () -> container.onExit(thread));
            thread.start();
            started = true;
        } finally {
            if (!started) {
                container.onExit(thread);
            }
        }
    }
}
