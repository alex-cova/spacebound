package java.lang;

import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import java.util.Objects;
import jdk.internal.misc.Unsafe;

/** Methods of <code>Thread</code> that the runtime does not have. See the README of these sources. */
public final class ThreadMethods {
    /** The two groups that the JVM makes for a program. The runtime has no group for a thread of the second. */
    private static final class Groups {
        static final ThreadGroup MAIN = new ThreadGroup(systemGroup(), "main", Thread.MAX_PRIORITY, false);

        static {
            Unsafe unsafe = Unsafe.getUnsafe();
            setMainGroup(MAIN, unsafe.objectFieldOffset(ThreadGroup.class, "maxPriority"),
                    unsafe.objectFieldOffset(ThreadGroup.class, "name"));
        }
    }

    /** The group that all virtual threads say they are in. It does not know them. */
    private static final class VirtualGroup {
        static final ThreadGroup GROUP =
                new ThreadGroup(Groups.MAIN.getParent(), "VirtualThreads", Thread.MAX_PRIORITY, false);
    }

    private static native ThreadGroup systemGroup();

    private static native void setMainGroup(ThreadGroup group, long priorityOffset, long nameOffset);

    /** The group a thread was made with, or null. */
    private static native ThreadGroup group(Thread thread);

    private static native boolean isTerminated(Thread thread);

    /** Stores the threads that run, as many as fit, and returns how many there are. */
    private static native int threads(Thread[] into);

    static ThreadGroup getThreadGroup(Thread thread) {
        if (isTerminated(thread)) {
            return null;
        }
        ThreadGroup group = group(thread);
        return group == null ? Groups.MAIN : group;
    }

    static ThreadGroup virtualThreadGroup() {
        return VirtualGroup.GROUP;
    }

    public static Thread[] getAllThreads() {
        Thread[] threads = new Thread[16];
        while (true) {
            int count = threads(threads);
            if (count <= threads.length) {
                return Arrays.copyOf(threads, count);
            }
            threads = new Thread[count + 16];
        }
    }

    /** Gives an exception the trace of a thread. */
    private static native void takeTrace(Thread thread, Throwable error);

    static StackTraceElement[] getStackTrace(Thread thread) {
        Throwable error = new Throwable();
        if (thread != Thread.currentThread()) {
            takeTrace(thread, error);
        }
        return error.getStackTrace();
    }

    static Map<Thread, StackTraceElement[]> getAllStackTraces() {
        Map<Thread, StackTraceElement[]> traces = new HashMap<>();
        for (Thread thread : getAllThreads()) {
            StackTraceElement[] trace = getStackTrace(thread);
            if (trace.length > 0 || thread.isAlive()) {
                traces.put(thread, trace);
            }
        }
        return traces;
    }

    static String genThreadName() {
        return nextName();
    }

    private static native String nextName();

    static Thread.Builder.OfPlatform ofPlatform() {
        return new ThreadBuilders.PlatformThreadBuilder();
    }

    static Thread.Builder.OfVirtual ofVirtual() {
        return new ThreadBuilders.VirtualThreadBuilder();
    }

    static Thread startVirtualThread(Runnable task) {
        Thread thread = new VirtualThread("", 0, Objects.requireNonNull(task));
        thread.start();
        return thread;
    }

    static void daemon(Thread thread, boolean on) {
        thread.setDaemon(on);
    }

    static void priority(Thread thread, int priority) {
        thread.setPriority(priority);
    }

    static void uncaughtExceptionHandler(Thread thread, Thread.UncaughtExceptionHandler handler) {
        thread.setUncaughtExceptionHandler(handler);
    }

    static int activeCount() {
        return Thread.currentThread().getThreadGroup().activeCount();
    }

    static int enumerate(Thread[] into) {
        return Thread.currentThread().getThreadGroup().enumerate(into);
    }

    static void checkAccess(Thread thread) {}
}
