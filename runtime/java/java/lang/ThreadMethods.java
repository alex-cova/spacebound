package java.lang;

import java.time.Duration;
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

    // From JDK 24 on, `ThreadLocal` reaches its maps through these. Those
    // JDKs keep the terminating thread locals in a map of their own; one map
    // holds both here, as in JDK 21.

    static ThreadLocal.ThreadLocalMap threadLocals(Thread self) {
        return self.threadLocals;
    }

    static void setThreadLocals(Thread self, ThreadLocal.ThreadLocalMap map) {
        self.threadLocals = map;
    }

    static ThreadLocal.ThreadLocalMap inheritableThreadLocals(Thread self) {
        return self.inheritableThreadLocals;
    }

    static void setInheritableThreadLocals(Thread self, ThreadLocal.ThreadLocalMap map) {
        self.inheritableThreadLocals = map;
    }

    static ThreadLocal.ThreadLocalMap terminatingThreadLocals(Thread self) {
        return self.threadLocals;
    }

    static void setTerminatingThreadLocals(Thread self, ThreadLocal.ThreadLocalMap map) {
        self.threadLocals = map;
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

    /** Every thread is its own carrier thread. */
    static Thread currentCarrierThread() {
        return Thread.currentThread();
    }

    static void setCurrentThread(Thread thread, Thread replacement) {}

    /** The bindings of scoped values, and the cache of them. A new thread has none. */
    private static final class Bindings {
        static final ThreadLocal<Object> OF_THREAD = new ThreadLocal<>();
        static final ThreadLocal<Object[]> CACHE = new ThreadLocal<>();
    }

    static Object scopedValueBindings() {
        return Bindings.OF_THREAD.get();
    }

    static void setScopedValueBindings(Object bindings) {
        Bindings.OF_THREAD.set(bindings);
    }

    static void ensureMaterializedForStackWalk(Object bindings) {}

    static Object findScopedValueBindings() {
        return null;
    }

    static Object[] scopedValueCache() {
        return Bindings.CACHE.get();
    }

    static void setScopedValueCache(Object[] cache) {
        Bindings.CACHE.set(cache);
    }

    static void sleep0(long millis) throws InterruptedException {
        if (millis > 0) {
            Thread.sleep(millis);
        }
    }

    static void yield0() {
        Thread.yield();
    }

    static Object getStackTrace0(Thread thread) {
        return getStackTrace(thread);
    }

    static Thread[] getThreads() {
        return getAllThreads();
    }

    static long getNextThreadIdOffset() {
        return 0L;
    }

    private static native String state(Thread thread);

    static Thread.State getState(Thread thread) {
        return Thread.State.valueOf(state(thread));
    }

    static void sleep(long millis, int nanos) throws InterruptedException {
        if (millis < 0) {
            throw new IllegalArgumentException("timeout value is negative");
        }
        if (nanos < 0 || nanos > 999999) {
            throw new IllegalArgumentException("nanosecond timeout value out of range");
        }
        if (nanos >= 500000 || (nanos != 0 && millis == 0)) {
            millis++;
        }
        sleep0(millis);
    }

    static void sleep(Duration duration) throws InterruptedException {
        Objects.requireNonNull(duration);
        long nanos = duration.toNanos();
        if (nanos < 0) {
            return;
        }
        sleep(nanos / 1_000_000L, (int) (nanos % 1_000_000L));
    }

    static void join(Thread thread, long millis, int nanos) throws InterruptedException {
        if (millis < 0) {
            throw new IllegalArgumentException("timeout value is negative");
        }
        if (nanos < 0 || nanos > 999999) {
            throw new IllegalArgumentException("nanosecond timeout value out of range");
        }
        if (nanos > 0) {
            millis = millis == Long.MAX_VALUE ? millis : millis + 1;
        }
        thread.join(millis);
    }

    static boolean join(Thread thread, Duration duration) throws InterruptedException {
        Objects.requireNonNull(duration);
        Thread.State state = getState(thread);
        if (state == Thread.State.NEW) {
            throw new IllegalThreadStateException("Thread not started");
        }
        if (state == Thread.State.TERMINATED) {
            return true;
        }
        long nanos = duration.toNanos();
        if (nanos <= 0) {
            return false;
        }
        long millis = nanos / 1_000_000L;
        if (nanos % 1_000_000L != 0) {
            millis++;
        }
        thread.join(millis);
        return getState(thread) == Thread.State.TERMINATED;
    }

    static void stop(Thread thread) {
        throw new UnsupportedOperationException();
    }

    static void suspend(Thread thread) {
        throw new UnsupportedOperationException();
    }

    static void resume(Thread thread) {
        throw new UnsupportedOperationException();
    }

    static int countStackFrames(Thread thread) {
        throw new UnsupportedOperationException();
    }

    static void dumpStack() {
        new Exception("Stack trace").printStackTrace();
    }
}
