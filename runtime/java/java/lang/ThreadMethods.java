package java.lang;

import java.util.Arrays;
import jdk.internal.misc.Unsafe;

/** Methods of <code>Thread</code> that the runtime does not have. See the README of these sources. */
final class ThreadMethods {
    /** The two groups that the JVM makes for a program. The runtime has no group for a thread of the second. */
    private static final class Groups {
        static final ThreadGroup MAIN = new ThreadGroup(systemGroup(), "main", Thread.MAX_PRIORITY, false);

        static {
            Unsafe unsafe = Unsafe.getUnsafe();
            setMainGroup(MAIN, unsafe.objectFieldOffset(ThreadGroup.class, "maxPriority"),
                    unsafe.objectFieldOffset(ThreadGroup.class, "name"));
        }
    }

    /** Holds no thread, since virtual threads run as others. */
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

    static Thread[] getAllThreads() {
        Thread[] threads = new Thread[16];
        while (true) {
            int count = threads(threads);
            if (count <= threads.length) {
                return Arrays.copyOf(threads, count);
            }
            threads = new Thread[count + 16];
        }
    }

    static int activeCount() {
        return Thread.currentThread().getThreadGroup().activeCount();
    }

    static int enumerate(Thread[] into) {
        return Thread.currentThread().getThreadGroup().enumerate(into);
    }

    static void checkAccess(Thread thread) {}
}
