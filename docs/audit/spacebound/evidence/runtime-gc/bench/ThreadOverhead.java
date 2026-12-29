import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.locks.LockSupport;

// Per-thread memory and start cost. Usage: ThreadOverhead <threads>
// Starts N threads that park until main releases them, holds them for 300 ms
// (peak RSS is read by the harness with wait4/rusage), then joins them.
public class ThreadOverhead {
    static final AtomicInteger started = new AtomicInteger();
    static volatile boolean done;

    public static void main(String[] args) throws Exception {
        int n = args.length > 0 ? Integer.parseInt(args[0]) : 100;
        Thread[] ts = new Thread[n];
        long t0 = System.nanoTime();
        for (int i = 0; i < n; i++) {
            ts[i] = new Thread(() -> {
                started.incrementAndGet();
                while (!done) LockSupport.park();
            });
            ts[i].start();
        }
        while (started.get() < n) Thread.sleep(1);
        long t1 = System.nanoTime();
        Thread.sleep(300);
        done = true;
        for (Thread t : ts) LockSupport.unpark(t);
        for (Thread t : ts) t.join();
        System.out.println("case=n" + n + " start_all_ms=" + String.format("%.2f", (t1 - t0) / 1e6)
                + " us_per_thread_start=" + String.format("%.2f", n == 0 ? 0 : (t1 - t0) / 1e3 / n));
    }
}
