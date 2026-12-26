package java.lang.ref;

import jdk.internal.misc.InnocuousThread;

/** What the reference handler thread of the JVM does. See the README of these sources. */
public final class ReferenceMethods {
    private ReferenceMethods() {}

    /** Starts with the first thread that waits for a reference. Others look for cleared ones themselves. */
    private static final class Handler implements Runnable {
        static {
            openPending();
            Thread thread = InnocuousThread.newSystemThread("Reference Handler", new Handler(), Thread.MAX_PRIORITY);
            thread.setDaemon(true);
            thread.start();
        }

        static void start() {}

        @Override
        public void run() {
            while (true) {
                processPending();
                waitForPending();
            }
        }
    }

    /** Has the collector tell of references that it clears from now on. */
    private static native void openPending();

    /** Returns after the collector cleared a reference. */
    private static native void waitForPending();

    static void handlePending() {
        Handler.start();
    }

    /** A reference that the collector cleared and nothing has heard of, or null. */
    private static native Reference<?> nextCleared();

    /** Hands the cleared references to their queues. Tells whether there were any. */
    public static boolean processPending() {
        boolean any = false;
        for (Reference<?> reference = nextCleared(); reference != null; reference = nextCleared()) {
            any = true;
            if (reference instanceof jdk.internal.ref.Cleaner cleaner) {
                cleaner.clean();
            } else {
                enqueue(reference);
            }
        }
        return any;
    }

    private static <T> void enqueue(Reference<T> reference) {
        reference.queue.enqueue(reference);
    }
}
