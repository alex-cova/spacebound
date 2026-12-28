import java.lang.management.LockInfo;
import java.lang.management.ManagementFactory;
import java.lang.management.MonitorInfo;
import java.lang.management.ThreadInfo;
import java.lang.management.ThreadMXBean;
import java.util.Arrays;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.locks.LockSupport;
import java.util.concurrent.locks.ReentrantLock;
import javax.management.MBeanServer;
import javax.management.ObjectName;

/** What the management beans say, also about threads that wait. */
public class ThreadDetails {
    static final ThreadMXBean THREADS = ManagementFactory.getThreadMXBean();
    static final Object MONITOR = new Object();
    static final Object NOTIFIED = new Object();
    static final ReentrantLock LOCK = new ReentrantLock();

    /** Without the hash code, which differs in each run. */
    static String text(LockInfo lock) {
        return lock == null ? "nothing" : lock.getClassName();
    }

    static void show(Thread thread) {
        ThreadInfo info = THREADS.getThreadInfo(thread.threadId(), Integer.MAX_VALUE);
        System.out.println(info.getThreadName() + ": " + info.getThreadState() + " for " + text(info.getLockInfo()) + " of "
                + info.getLockOwnerName() + " " + (info.getLockOwnerId() == Thread.currentThread().threadId()) + ", blocked "
                + info.getBlockedCount() + " " + info.getBlockedTime() + ", waited " + info.getWaitedCount() + " "
                + info.getWaitedTime() + ", daemon " + info.isDaemon() + ", priority " + info.getPriority() + ", "
                + info.isInNative() + " " + info.isSuspended() + " " + (info.getThreadId() == thread.threadId()));
        System.out.println(Arrays.stream(info.getStackTrace()).anyMatch(frame -> frame.getClassName().startsWith("ThreadDetails"))
                + " " + THREADS.getThreadInfo(thread.threadId()).getStackTrace().length + " "
                + THREADS.getThreadInfo(thread.threadId(), 1).getStackTrace().length);
    }

    static Thread start(String name, Thread.State expected, Runnable task) throws InterruptedException {
        Thread thread = new Thread(task, name);
        thread.setDaemon(true);
        thread.start();
        while (thread.getState() != expected) Thread.sleep(1);
        return thread;
    }

    /** The beans as tools find them, by name. */
    static void beans() throws Exception {
        MBeanServer server = ManagementFactory.getPlatformMBeanServer();
        for (String type : new String[] {"Runtime", "Threading", "Memory", "OperatingSystem", "ClassLoading", "Other"}) {
            System.out.println(type + " " + server.isRegistered(new ObjectName("java.lang:type=" + type)));
        }
        System.out.println(server.getAttribute(new ObjectName("java.lang:type=Threading"), "DaemonThreadCount").getClass());
        System.out.println(server.getMBeanInfo(new ObjectName("java.lang:type=Memory")).getAttributes().length);
        long self = Thread.currentThread().threadId();
        long before = THREADS.getThreadCpuTime(self);
        while (THREADS.getCurrentThreadCpuTime() - before < 50_000_000) Math.sin(before);
        System.out.println((THREADS.getThreadUserTime(self) > 0) + " " + THREADS.getThreadCpuTime(1_000_000) + " "
                + THREADS.isThreadCpuTimeEnabled());
    }

    public static void main(String[] args) throws Exception {
        beans();
        CountDownLatch end = new CountDownLatch(1);
        synchronized (MONITOR) {
            LOCK.lock();
            show(start("monitor", Thread.State.BLOCKED, () -> {
                synchronized (MONITOR) {
                    System.out.print("");
                }
            }));
            show(start("lock", Thread.State.WAITING, () -> {
                LOCK.lock();
                LOCK.unlock();
            }));
            show(start("notified", Thread.State.WAITING, () -> {
                synchronized (NOTIFIED) {
                    try {
                        NOTIFIED.wait();
                    } catch (InterruptedException e) {
                        throw new IllegalStateException(e);
                    }
                }
            }));
            show(start("latch", Thread.State.TIMED_WAITING, () -> {
                try {
                    end.await(1, java.util.concurrent.TimeUnit.HOURS);
                } catch (InterruptedException e) {
                    throw new IllegalStateException(e);
                }
            }));
            show(start("parked", Thread.State.WAITING, LockSupport::park));
            Thread sleeping = start("sleeping", Thread.State.TIMED_WAITING, () -> {
                try {
                    Thread.sleep(3_600_000);
                } catch (InterruptedException e) {
                    throw new IllegalStateException(e);
                }
            });
            show(sleeping);
            show(start("joining", Thread.State.WAITING, () -> {
                try {
                    sleeping.join();
                } catch (InterruptedException e) {
                    throw new IllegalStateException(e);
                }
            }));

            long self = Thread.currentThread().threadId();
            ThreadInfo[] some = THREADS.getThreadInfo(new long[] {self, 1_000_000}, true, false);
            System.out.println(some.length + " " + some[1] + " " + some[0].getThreadState() + " " + some[0].getLockName());
            for (MonitorInfo monitor : some[0].getLockedMonitors()) System.out.println("locked " + monitor.getClassName());
            System.out.println(some[0].getLockedSynchronizers().length + " "
                    + Arrays.stream(THREADS.dumpAllThreads(true, false)).filter(info -> info.getThreadName().equals("lock")).count());
            LOCK.unlock();
        }

        Thread ended = new Thread(() -> {});
        System.out.println(THREADS.getThreadInfo(ended.threadId()));
        ended.start();
        ended.join();
        System.out.println(THREADS.getThreadInfo(ended.threadId()));
        for (Runnable wrong : new Runnable[] {() -> THREADS.getThreadInfo(0), () -> THREADS.getThreadInfo(1, -1)}) {
            try {
                wrong.run();
            } catch (IllegalArgumentException e) {
                System.out.println(e.getMessage());
            }
        }
    }
}
