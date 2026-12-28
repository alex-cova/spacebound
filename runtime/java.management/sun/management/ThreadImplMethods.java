package sun.management;

import java.util.ArrayList;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Map;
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

    static Thread[] getThreads() {
        return SharedSecrets.getJavaLangAccess().getAllThreads();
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
}
