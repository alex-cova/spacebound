import java.util.*;
import java.util.concurrent.*;

/// Monitors held many at a time and reentered: more nested locks than the
/// runtime remembers per thread, reentry at every depth, `wait` inside
/// nested locks, a notify without the lock, and threads that each lock their
/// own objects at the same time.
public class MonitorNesting {
    static final Object[] locks = new Object[24];

    static int nest(int depth) {
        if (depth == locks.length) {
            int held = 0;
            for (Object lock : locks) held += Thread.holdsLock(lock) ? 1 : 0;
            return held;
        }
        synchronized (locks[depth]) {
            synchronized (locks[depth]) { // reentry
                return nest(depth + 1);
            }
        }
    }

    public static void main(String[] args) throws Exception {
        for (int i = 0; i < locks.length; i++) locks[i] = new Object();
        System.out.println("held at the bottom " + nest(0) + " of " + locks.length);
        int after = 0;
        for (Object lock : locks) after += Thread.holdsLock(lock) ? 1 : 0;
        System.out.println("held after " + after);

        // A wait inside 20 locks releases only the one waited on.
        Object outer = locks[19], inner = new Object();
        CountDownLatch waiting = new CountDownLatch(1);
        Thread waiter = new Thread(() -> {
            try {
                nestThenWait(0, inner, waiting);
            } catch (InterruptedException e) {
                System.out.println("interrupted");
            }
        });
        waiter.start();
        waiting.await();
        synchronized (inner) {
            inner.notifyAll();
        }
        waiter.join();
        System.out.println("outer free after the waiter: " + !Thread.holdsLock(outer));

        try {
            new Object().notify();
        } catch (IllegalMonitorStateException e) {
            System.out.println("notify without the lock: " + e.getClass().getSimpleName());
        }

        // Threads with private locks, and one shared counter under its lock.
        int threads = 8, rounds = 20000;
        long[] counts = new long[threads];
        Object shared = new Object();
        long[] total = {0};
        Thread[] all = new Thread[threads];
        for (int t = 0; t < threads; t++) {
            int id = t;
            Object mine = new Object();
            all[t] = new Thread(() -> {
                for (int i = 0; i < rounds; i++) {
                    synchronized (mine) {
                        synchronized (mine) {
                            counts[id]++;
                        }
                    }
                    if (i % 100 == 0) {
                        synchronized (shared) {
                            total[0]++;
                        }
                    }
                }
            });
            all[t].start();
        }
        for (Thread t : all) t.join();
        System.out.println("private " + Arrays.stream(counts).sum() + " shared " + total[0]);
    }

    static void nestThenWait(int depth, Object inner, CountDownLatch waiting) throws InterruptedException {
        if (depth == 20) {
            synchronized (inner) {
                waiting.countDown();
                inner.wait();
                int held = 0;
                for (int i = 0; i < 20; i++) held += Thread.holdsLock(locks[i]) ? 1 : 0;
                System.out.println("woken holding " + held + " outer locks and the inner: " + Thread.holdsLock(inner));
            }
            return;
        }
        synchronized (locks[depth]) {
            nestThenWait(depth + 1, inner, waiting);
        }
    }
}
