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

    /** Registers an object that overrides finalize()V for finalization. */
    public static void registerFinalizer(Object object) {
        registerFinalizer0(object);
        Handler.start();
    }

    private static native void registerFinalizer0(Object object);

    /** Runs one ready finalizer, or returns false when none is ready. */
    private static native boolean processFinalizers();

    /** Hands the cleared references to their queues. Tells whether there were any. */
    public static boolean processPending() {
        boolean any = false;
        for (Reference<?> reference = nextCleared(); reference != null; reference = nextCleared()) {
            any = true;
            enqueue(reference);
        }
        while (true) {
            try {
                if (!processFinalizers()) break;
                any = true;
            } catch (Throwable ignored) {
                any = true;
            }
        }
        return any;
    }

    private static <T> void enqueue(Reference<T> reference) {
        reference.queue.enqueue(reference);
    }
}
