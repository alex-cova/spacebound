import java.lang.management.ManagementFactory;
import java.lang.management.ThreadMXBean;
import java.util.Arrays;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.locks.ReentrantLock;

/** Threads that wait for each other in a circle, and one that waits for them. */
public class Deadlocks {
    private static Thread start(String name, Runnable task) {
        Thread thread = new Thread(task, name);
        thread.setDaemon(true);
        thread.start();
        return thread;
    }

    private static void report(String what, long[] ids, List<Thread> threads) {
        List<String> names = ids == null ? null : Arrays.stream(ids).mapToObj(id -> threads.stream()
                .filter(thread -> thread.threadId() == id).findFirst().map(Thread::getName).orElse("other")).sorted().toList();
        System.out.println(what + " " + names);
    }

    private static void await(CountDownLatch latch) {
        latch.countDown();
        try {
            latch.await();
        } catch (InterruptedException e) {
            throw new IllegalStateException(e);
        }
    }

    public static void main(String[] args) throws InterruptedException {
        ThreadMXBean bean = ManagementFactory.getThreadMXBean();
        report("before", bean.findDeadlockedThreads(), List.of());
        Object left = new Object();
        Object right = new Object();
        ReentrantLock first = new ReentrantLock();
        ReentrantLock second = new ReentrantLock();
        CountDownLatch monitors = new CountDownLatch(2);
        CountDownLatch locks = new CountDownLatch(2);
        List<Thread> threads = List.of(
                start("left", () -> {
                    synchronized (left) {
                        await(monitors);
                        synchronized (right) {
                            System.out.println("not here");
                        }
                    }
                }),
                start("right", () -> {
                    synchronized (right) {
                        await(monitors);
                        synchronized (left) {
                            System.out.println("not here");
                        }
                    }
                }),
                start("first", () -> {
                    first.lock();
                    await(locks);
                    second.lock();
                }),
                start("second", () -> {
                    second.lock();
                    await(locks);
                    first.lock();
                }));
        monitors.await();
        Thread watcher = start("watcher", () -> {
            synchronized (left) {
                System.out.println("not here");
            }
        });
        while (watcher.getState() != Thread.State.BLOCKED
                || threads.stream().anyMatch(thread -> thread.getState() == Thread.State.RUNNABLE)) {
            Thread.sleep(5);
        }
        Thread.sleep(50);
        List<Thread> all = new java.util.ArrayList<>(threads);
        all.add(watcher);
        report("monitors", bean.findMonitorDeadlockedThreads(), all);
        report("all", bean.findDeadlockedThreads(), all);
    }
}
