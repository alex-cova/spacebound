import com.sun.management.HotSpotDiagnosticMXBean;
import com.sun.management.UnixOperatingSystemMXBean;
import java.lang.management.GarbageCollectorMXBean;
import java.lang.management.ManagementFactory;
import java.lang.management.MemoryPoolMXBean;
import java.lang.management.MemoryType;
import java.lang.management.ThreadInfo;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.locks.AbstractOwnableSynchronizer;
import java.util.concurrent.locks.ReentrantLock;
import java.util.concurrent.locks.ReentrantReadWriteLock;
import javax.management.MBeanServer;
import javax.management.ObjectName;

/** What the beans tell about the computer, the heap and the locks that threads own. */
public class SystemFigures {
    static class Mine extends AbstractOwnableSynchronizer {
        void take() {
            setExclusiveOwnerThread(Thread.currentThread());
        }
    }

    static volatile double sink;

    public static void main(String[] args) throws Exception {
        system();
        heap();
        locks();
        diagnostics();
        server();
    }

    static void system() {
        UnixOperatingSystemMXBean system = (UnixOperatingSystemMXBean) ManagementFactory.getOperatingSystemMXBean();
        System.out.println(system.getName().equals(System.getProperty("os.name")) + " " + system.getAvailableProcessors());
        long start = System.nanoTime();
        long own = system.getProcessCpuTime();
        long spent;
        // A busy machine gives a program little of its time, so this waits for its share.
        do {
            for (int i = 0; i < 100_000; i++) sink += Math.sqrt(start);
            spent = system.getProcessCpuTime() - own;
        } while (spent <= 50_000_000 && System.nanoTime() - start < 20_000_000_000L);
        System.out.println("own time " + (own > 0) + " " + (spent > 50_000_000));
        double ownLoad = system.getProcessCpuLoad(), load = system.getCpuLoad();
        System.out.println("loads " + (ownLoad >= 0 && ownLoad <= 1) + " " + (load >= 0 && load <= 1));
        System.out.println("memory " + (system.getTotalMemorySize() > 100_000_000) + " " + (system.getFreeMemorySize() > 0)
                + " " + (system.getFreeMemorySize() <= system.getTotalMemorySize()) + " " + (system.getCommittedVirtualMemorySize() > 1_000_000)
                + " " + (system.getTotalSwapSpaceSize() >= system.getFreeSwapSpaceSize()) + " " + (system.getFreeSwapSpaceSize() >= 0));
        System.out.println("files " + (system.getOpenFileDescriptorCount() >= 3)
                + " " + (system.getMaxFileDescriptorCount() >= system.getOpenFileDescriptorCount()));
    }

    static void heap() {
        List<Object> kept = new ArrayList<>();
        long before = collections();
        for (int i = 0; i < 200; i++) kept.add(new byte[100_000]);
        System.gc();
        System.out.println("collections " + (collections() > before) + " " + kept.size());
        // Before a first collection, G1 can count nothing as used.
        long all = 0;
        for (MemoryPoolMXBean pool : ManagementFactory.getMemoryPoolMXBeans()) {
            if (pool.getType() != MemoryType.HEAP) continue;
            all += pool.getUsage().getUsed();
            if (!pool.isValid() || pool.getMemoryManagerNames().length == 0) System.out.println("odd pool " + pool.getName());
        }
        System.out.println("pools " + (all > 0));
        for (GarbageCollectorMXBean collector : ManagementFactory.getGarbageCollectorMXBeans()) {
            if (!collector.isValid() || collector.getMemoryPoolNames().length == 0) System.out.println("odd collector " + collector.getName());
        }
    }

    static long collections() {
        long count = 0;
        for (GarbageCollectorMXBean collector : ManagementFactory.getGarbageCollectorMXBeans()) count += collector.getCollectionCount();
        return count;
    }

    static void locks() throws Exception {
        CountDownLatch taken = new CountDownLatch(1), done = new CountDownLatch(1);
        ReentrantLock lock = new ReentrantLock(), free = new ReentrantLock();
        ReentrantReadWriteLock both = new ReentrantReadWriteLock();
        Mine mine = new Mine();
        Thread owner = new Thread(() -> {
            lock.lock();
            both.writeLock().lock();
            mine.take();
            free.lock();
            free.unlock();
            taken.countDown();
            try {
                done.await();
            } catch (InterruptedException e) {
                System.out.println(e);
            }
        }, "owner");
        owner.start();
        taken.await();
        while (owner.getState() != Thread.State.WAITING) Thread.onSpinWait();
        for (ThreadInfo info : ManagementFactory.getThreadMXBean().dumpAllThreads(true, true)) {
            if (!info.getThreadName().equals("owner") && !info.getThreadName().equals("main")) continue;
            List<String> names = new ArrayList<>();
            for (var one : info.getLockedSynchronizers()) names.add(one.getClassName());
            names.sort(null);
            System.out.println(info.getThreadName() + " " + info.getThreadState() + " " + names);
        }
        ThreadInfo one = ManagementFactory.getThreadMXBean().getThreadInfo(new long[] {owner.threadId()}, false, true)[0];
        System.out.println(one.getLockedSynchronizers().length + " " + one.getLockedMonitors().length);
        done.countDown();
        owner.join();
    }

    static void diagnostics() throws Exception {
        HotSpotDiagnosticMXBean diagnostics = ManagementFactory.getPlatformMXBean(HotSpotDiagnosticMXBean.class);
        try {
            diagnostics.getVMOption("NoSuchOption");
        } catch (IllegalArgumentException e) {
            System.out.println(e);
        }
        System.out.println(ManagementFactory.getThreadMXBean() instanceof com.sun.management.ThreadMXBean);
    }

    static void server() throws Exception {
        MBeanServer server = ManagementFactory.getPlatformMBeanServer();
        ObjectName system = new ObjectName("java.lang:type=OperatingSystem");
        System.out.println((Long) server.getAttribute(system, "TotalMemorySize") > 0);
        System.out.println((Double) server.getAttribute(system, "ProcessCpuLoad") >= 0);
        System.out.println(server.queryNames(new ObjectName("java.lang:type=MemoryPool,*"), null).size() > 0);
        System.out.println(server.queryNames(new ObjectName("java.lang:type=GarbageCollector,*"), null).size() > 0);
        System.out.println(server.isRegistered(new ObjectName("com.sun.management:type=HotSpotDiagnostic")));
    }
}
