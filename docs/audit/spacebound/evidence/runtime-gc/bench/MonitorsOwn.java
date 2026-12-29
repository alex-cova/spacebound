// Monitors, with the counter of each worker allocated by that worker, so that workers do not share cache lines.
//   single:  one thread enters/exits the monitor of one object
//   private_tN: N threads, each on its own private object (no sharing; a
//            per-object lock implementation scales, a global table lock does not)
//   distinct: one thread locks each of <distinct objects> new objects once
//            ("nolock" allocates them without locking: the memory baseline)
public class MonitorsOwn {
    static final class Counter {
        long value;
        synchronized void inc() { value++; }
    }

    static final class Worker extends Thread {
        final long count;
        Counter c;
        Worker(long count) { this.count = count; }
        public void run() { c = new Counter();
            for (long i = 0; i < count; i++) c.inc();
        }
    }

    public static void main(String[] args) throws Exception {
        long n = args.length > 0 ? Long.parseLong(args[0]) : 5_000_000L;
        int maxThreads = args.length > 1 ? Integer.parseInt(args[1]) : 8;
        int distinct = args.length > 2 ? Integer.parseInt(args[2]) : 1_000_000;
        boolean lock = args.length <= 3 || !args[3].equals("nolock");

        Counter one = new Counter();
        long t0 = System.nanoTime();
        for (long i = 0; i < n; i++) one.inc();
        long t1 = System.nanoTime();
        System.out.println("case=single ns_per_lock=" + String.format("%.1f", (t1 - t0) / (double) n) + " checksum=" + one.value);

        for (int threads = 1; threads <= maxThreads; threads *= 2) {
            Worker[] ws = new Worker[threads];
            for (int i = 0; i < threads; i++) ws[i] = new Worker(n);
            t0 = System.nanoTime();
            for (Worker w : ws) w.start();
            long sum = 0;
            for (Worker w : ws) { w.join(); sum += w.c.value; }
            t1 = System.nanoTime();
            System.out.println("case=private_t" + threads + " wall_ms=" + String.format("%.1f", (t1 - t0) / 1e6)
                    + " ns_per_lock_per_thread=" + String.format("%.1f", (t1 - t0) / (double) n) + " checksum=" + sum);
        }

        Counter[] many = new Counter[distinct];
        for (int i = 0; i < distinct; i++) many[i] = new Counter();
        t0 = System.nanoTime();
        for (int i = 0; i < distinct; i++) {
            if (lock) many[i].inc(); else many[i].value++;
        }
        t1 = System.nanoTime();
        System.out.println("case=distinct ns_per_first_lock=" + String.format("%.1f", (t1 - t0) / (double) distinct)
                + " checksum=" + many[distinct - 1].value);
    }
}
