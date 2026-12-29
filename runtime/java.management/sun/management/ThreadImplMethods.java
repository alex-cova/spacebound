package sun.management;

import java.lang.management.ThreadInfo;
import java.lang.reflect.Constructor;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.Comparator;
import java.util.IdentityHashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.locks.AbstractOwnableSynchronizer;
import java.util.concurrent.locks.LockSupport;
import jdk.internal.access.SharedSecrets;
import jdk.internal.misc.Unsafe;

/** Methods that replace native ones of <code>ThreadImpl</code>. See the README of these sources. */
final class ThreadImplMethods {
    /** Where a lock of <code>java.util.concurrent</code> has its owner. */
    private static final class Owner {
        static final long OFFSET =
                Unsafe.getUnsafe().objectFieldOffset(AbstractOwnableSynchronizer.class, "exclusiveOwnerThread");
    }

    /** The oldest first, as in the JVM. */
    static Thread[] getThreads() {
        Thread[] threads = SharedSecrets.getJavaLangAccess().getAllThreads();
        Arrays.sort(threads, new Comparator<Thread>() {
            @Override
            public int compare(Thread one, Thread other) {
                return Long.compare(one.threadId(), other.threadId());
            }
        });
        return threads;
    }

    /** Makes descriptions of threads. The JVM calls these constructors, which are private. */
    private static final class Infos {
        static final Constructor<ThreadInfo> PLAIN;
        static final Constructor<ThreadInfo> WITH_LOCKS;

        static {
            try {
                PLAIN = ThreadInfo.class.getDeclaredConstructor(
                        Thread.class, int.class, Object.class, Thread.class, long.class, long.class, long.class,
                        long.class, StackTraceElement[].class);
                WITH_LOCKS = ThreadInfo.class.getDeclaredConstructor(
                        Thread.class, int.class, Object.class, Thread.class, long.class, long.class, long.class,
                        long.class, StackTraceElement[].class, Object[].class, int[].class, Object[].class);
                PLAIN.setAccessible(true);
                WITH_LOCKS.setAccessible(true);
            } catch (NoSuchMethodException e) {
                throw new AssertionError(e);
            }
        }
    }

    static void getThreadInfo1(long[] ids, int maxDepth, ThreadInfo[] result) {
        Map<Long, Thread> threads = threads();
        for (int i = 0; i < ids.length; i++) {
            result[i] = info(threads.get(ids[i]), maxDepth, false, null);
        }
    }

    static ThreadInfo[] dumpThreads0(long[] ids, boolean lockedMonitors, boolean lockedSynchronizers, int maxDepth) {
        Map<Long, Thread> threads = threads();
        Map<Thread, List<Object>> locks = lockedSynchronizers ? locks() : null;
        List<ThreadInfo> infos = new ArrayList<>();
        if (ids == null) {
            for (Thread thread : threads.values()) {
                ThreadInfo info = info(thread, maxDepth, lockedMonitors, locks);
                if (info != null) infos.add(info);
            }
        } else {
            for (long id : ids) infos.add(info(threads.get(id), maxDepth, lockedMonitors, locks));
        }
        return infos.toArray(new ThreadInfo[0]);
    }

    private static Map<Long, Thread> threads() {
        Map<Long, Thread> threads = new LinkedHashMap<>();
        for (Thread thread : getThreads()) threads.put(thread.threadId(), thread);
        return threads;
    }

    /**
     * What a thread does, or null if it has ended. A <code>maxDepth</code> of -1 asks for the whole trace. The frame that
     * locked a monitor is not known, which <code>MonitorInfo</code> has the depth -1 for.
     */
    private static ThreadInfo info(
            Thread thread, int maxDepth, boolean lockedMonitors, Map<Thread, List<Object>> locks) {
        if (thread == null) return null;
        Thread.State state = thread.getState();
        if (state == Thread.State.NEW || state == Thread.State.TERMINATED) return null;
        Object lock = null;
        Thread owner = null;
        if (state != Thread.State.RUNNABLE) {
            lock = monitorAwaited(thread);
            if (lock != null) {
                owner = monitorHolder(thread);
            } else {
                lock = LockSupport.getBlocker(thread);
                owner = holder(thread, true);
            }
        }
        StackTraceElement[] trace = maxDepth == 0 ? new StackTraceElement[0] : thread.getStackTrace();
        if (maxDepth > 0 && maxDepth < trace.length) trace = Arrays.copyOf(trace, maxDepth);
        long blocked = waits(thread, true);
        long waited = waits(thread, false);
        try {
            if (!lockedMonitors && locks == null) {
                return Infos.PLAIN.newInstance(thread, bits(state), lock, owner, blocked, -1L, waited, -1L, trace);
            }
            Set<Object> monitors = Collections.newSetFromMap(new IdentityHashMap<>());
            for (int i = 0; lockedMonitors; i++) {
                Object monitor = monitorOf(thread, i);
                if (monitor == null) break;
                monitors.add(monitor);
            }
            int[] depths = new int[monitors.size()];
            Arrays.fill(depths, -1);
            List<Object> owned = locks == null ? null : locks.get(thread);
            return Infos.WITH_LOCKS.newInstance(
                    thread, bits(state), lock, owner, blocked, -1L, waited, -1L, trace, monitors.toArray(), depths,
                    owned == null ? null : owned.toArray());
        } catch (ReflectiveOperationException e) {
            throw new AssertionError(e);
        }
    }

    /** The locks of <code>java.util.concurrent</code> that each thread owns. */
    private static Map<Thread, List<Object>> locks() {
        Map<Thread, List<Object>> locks = new IdentityHashMap<>();
        for (Object lock : ownedLocks(AbstractOwnableSynchronizer.class, Owner.OFFSET)) {
            Thread owner = (Thread) Unsafe.getUnsafe().getReferenceVolatile(lock, Owner.OFFSET);
            if (owner != null) locks.computeIfAbsent(owner, key -> new ArrayList<>()).add(lock);
        }
        return locks;
    }

    /** The objects of a class, or of one that extends it, whose field at <code>offset</code> is not null. Searches the whole heap. */
    private static native Object[] ownedLocks(Class<?> type, long offset);

    /** The state as the JVM TI has it. See <code>jdk.internal.misc.VM.toThreadState</code>. */
    private static int bits(Thread.State state) {
        return switch (state) {
            case NEW -> 0;
            case RUNNABLE -> 0x0005;
            case BLOCKED -> 0x0401;
            case WAITING -> 0x0091;
            case TIMED_WAITING -> 0x00A1;
            case TERMINATED -> 0x0002;
        };
    }

    static long getThreadTotalCpuTime0(long id) {
        return cpuTime(id, false);
    }

    static long getThreadUserCpuTime0(long id) {
        return cpuTime(id, true);
    }

    static void getThreadTotalCpuTime1(long[] ids, long[] result) {
        for (int i = 0; i < ids.length; i++) result[i] = cpuTime(ids[i], false);
    }

    static void getThreadUserCpuTime1(long[] ids, long[] result) {
        for (int i = 0; i < ids.length; i++) result[i] = cpuTime(ids[i], true);
    }

    /** Of the current thread for the number 0. -1 for a thread that does not run. */
    private static long cpuTime(long id, boolean user) {
        Thread thread = id == 0 ? Thread.currentThread() : threads().get(id);
        return thread == null ? -1 : cpuTime(thread, user);
    }

    private static native long cpuTime(Thread thread, boolean user);

    /** The system always measures it. */
    static void setThreadCpuTimeEnabled0(boolean enable) {}

    /** The times of waiting are not measured, and nothing calls these. */
    static void setThreadContentionMonitoringEnabled0(boolean enable) {
        throw new UnsupportedOperationException("Thread contention monitoring is not supported");
    }

    static void resetContentionTimes0(long id) {
        throw new UnsupportedOperationException("Thread contention monitoring is not supported");
    }

    // The memory of single threads is not measured, and nothing calls these.

    static long getThreadAllocatedMemory0(long id) {
        throw new UnsupportedOperationException("Thread allocated memory measurement is not supported");
    }

    static void getThreadAllocatedMemory1(long[] ids, long[] result) {
        throw new UnsupportedOperationException("Thread allocated memory measurement is not supported");
    }

    static long getTotalThreadAllocatedMemory() {
        throw new UnsupportedOperationException("Thread allocated memory measurement is not supported");
    }

    static void setThreadAllocatedMemoryEnabled0(boolean enable) {
        throw new UnsupportedOperationException("Thread allocated memory measurement is not supported");
    }

    static Thread[] findMonitorDeadlockedThreads0() {
        return deadlocked(false);
    }

    static Thread[] findDeadlockedThreads0() {
        return deadlocked(true);
    }

    /** The threads that wait for each other in a circle, or null. */
    private static Thread[] deadlocked(boolean withLocks) {
        List<Thread> found = new ArrayList<>();
        Map<Thread, Thread> seenFrom = new IdentityHashMap<>();
        for (Thread start : getThreads()) {
            Thread thread = start;
            while (thread != null && !seenFrom.containsKey(thread)) {
                seenFrom.put(thread, start);
                thread = holder(thread, withLocks);
            }
            if (thread != null && seenFrom.get(thread) == start) {
                Thread first = thread;
                do {
                    found.add(thread);
                    thread = holder(thread, withLocks);
                } while (thread != null && thread != first);
            }
        }
        return found.isEmpty() ? null : found.toArray(new Thread[0]);
    }

    /** The thread that has what this one waits for. */
    private static Thread holder(Thread thread, boolean withLocks) {
        Thread holder = monitorHolder(thread);
        if (holder == null && withLocks && LockSupport.getBlocker(thread) instanceof AbstractOwnableSynchronizer lock) {
            return (Thread) Unsafe.getUnsafe().getReferenceVolatile(lock, Owner.OFFSET);
        }
        return holder;
    }

    /** The owner of the monitor that a thread waits to enter, or null. */
    private static native Thread monitorHolder(Thread thread);

    /** The object that a thread waits to lock, or whose <code>wait</code> it called, or null. */
    private static native Object monitorAwaited(Thread thread);

    /** One of the objects that a thread has locked, or null after the last one. */
    private static native Object monitorOf(Thread thread, int index);

    /** How often a thread has waited, to lock an object or for anything else. */
    private static native long waits(Thread thread, boolean toLock);
}
