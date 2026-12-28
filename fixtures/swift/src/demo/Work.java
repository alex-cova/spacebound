package demo;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.atomic.AtomicInteger;

/** Calls from many threads, while Java has threads of its own. */
public class Work {
    private static final ThreadLocal<int[]> CALLS = ThreadLocal.withInitial(() -> new int[1]);
    private static final AtomicInteger TOTAL = new AtomicInteger();
    private static final List<String> KEPT = new ArrayList<>();

    /** How often this thread was here. */
    public static int mine() { TOTAL.incrementAndGet(); return ++CALLS.get()[0]; }
    public static int total() { return TOTAL.get(); }

    /** Makes garbage around objects that it still needs. */
    public static String churn(String seed, int rounds) {
        List<String> parts = new ArrayList<>();
        for (int i = 0; i < rounds; i++) {
            parts.add(seed + i);
            if (parts.size() > 50) parts.subList(0, 25).clear();
        }
        return parts.get(0) + ".." + parts.get(parts.size() - 1);
    }

    public static synchronized int keep(String text) { KEPT.add(text); return KEPT.size(); }
    public static synchronized String kept(int index) { return KEPT.get(index); }

    /** Java's own threads. */
    public static int pool(int tasks) throws Exception {
        ExecutorService pool = Executors.newFixedThreadPool(4);
        List<Future<Integer>> results = new ArrayList<>();
        for (int i = 0; i < tasks; i++) {
            int n = i;
            results.add(pool.submit(() -> churn("p", 20 + n).length()));
        }
        int sum = 0;
        for (Future<Integer> result : results) sum += result.get();
        pool.shutdown();
        return sum;
    }

    public static String threadName() { return Thread.currentThread().getName(); }
    public static boolean alive() { return Thread.currentThread().isAlive() && !Thread.currentThread().isDaemon(); }
    public static int threads() { return Thread.getAllStackTraces().size(); }
    public static void collect() { System.gc(); }
    public static void pause(int ms) throws InterruptedException { Thread.sleep(ms); }
}
