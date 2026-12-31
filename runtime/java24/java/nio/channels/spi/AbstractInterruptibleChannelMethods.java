package java.nio.channels.spi;

import sun.nio.ch.Interruptible;

/**
 * Methods of <code>AbstractInterruptibleChannel</code> that replace those of the
 * JDK. From JDK 24 on, a blocked thread is woken by a second call.
 */
final class AbstractInterruptibleChannelMethods {
    /** What to run when the current thread is interrupted, or null to run nothing. */
    static void blockedOn(Interruptible blocker) {
        Thread thread = Thread.currentThread();
        onInterrupt(blocker == null ? null : new Runnable() {
            @Override
            public void run() {
                blocker.interrupt(thread);
                blocker.postInterrupt();
            }
        });
    }

    private static native void onInterrupt(Runnable action);
}
