// Java 21 virtual threads: many threads, blocking, synchronized and locks,
// interrupts, ThreadLocal, names, isVirtual, and the per-task executor.
import java.time.Duration;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.*;
import java.util.concurrent.locks.*;

public class VirtualThreads {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static int counter;

    public static void main(String[] args) throws Exception {
        AtomicInteger sum = new AtomicInteger();
        Object lock = new Object();
        ReentrantLock rl = new ReentrantLock();
        List<Thread> ts = new ArrayList<>();
        for (int i = 0; i < 2000; i++) {
            final int id = i;
            ts.add(Thread.ofVirtual().name("v-" + i).start(() -> {
                try { Thread.sleep(Duration.ofMillis(1)); } catch (InterruptedException e) { return; }
                synchronized (lock) { counter++; }
                rl.lock();
                try { sum.addAndGet(id); } finally { rl.unlock(); }
            }));
        }
        for (Thread t : ts) t.join();
        p("virtual", counter + " " + sum.get() + " " + ts.get(5).getName() + " " + ts.get(5).isVirtual() + " " + ts.get(5).getState());
        try (var ex = Executors.newVirtualThreadPerTaskExecutor()) {
            List<Future<Integer>> fs = new ArrayList<>();
            for (int i = 0; i < 100; i++) { final int k = i; fs.add(ex.submit(() -> k * k)); }
            int s = 0;
            for (Future<Integer> f : fs) s += f.get();
            p("executor", s);
        }
        ThreadLocal<String> tl = ThreadLocal.withInitial(() -> "init");
        tl.set("main");
        String[] seen = new String[1];
        Thread v = Thread.startVirtualThread(() -> seen[0] = tl.get() + " " + Thread.currentThread().isVirtual());
        v.join();
        p("thread local", seen[0] + " " + tl.get() + " " + Thread.currentThread().isVirtual());
        CountDownLatch l = new CountDownLatch(1);
        String[] r = new String[1];
        Thread w = Thread.ofVirtual().start(() -> { try { l.await(); r[0] = "released"; } catch (InterruptedException e) { r[0] = "interrupted"; } });
        Thread.sleep(20);
        w.interrupt();
        w.join();
        p("interrupt", r[0]);
        Thread u = Thread.ofVirtual().unstarted(() -> { });
        p("unstarted", u.getState() + " " + u.isDaemon() + " '" + u.getName() + "'");
        u.start();
        u.join();
        Thread pinned = Thread.ofVirtual().start(() -> { synchronized (lock) { try { lock.wait(10); } catch (InterruptedException e) { } } });
        pinned.join();
        p("wait in virtual", "ok");
    }
}
