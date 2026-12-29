// Multi-threaded allocation scaling. Usage: ThreadAlloc <threads> <allocations per thread>
// Each thread allocates 16-byte objects into a private 1024-slot ring (they
// reach the heap and die soon). The per-thread work is fixed, so perfect
// scaling keeps the wall time flat as threads are added.
public class ThreadAlloc {
    static final class Point {
        int x, y;
        Point(int x, int y) { this.x = x; this.y = y; }
    }

    static final class Worker extends Thread {
        final long count;
        long sum;
        Worker(long count) { this.count = count; }
        public void run() {
            Object[] ring = new Object[1024];
            long s = 0;
            for (long i = 0; i < count; i++) {
                Point p = new Point((int) i, (int) (i >>> 3));
                ring[(int) (i & 1023)] = p;
                s += p.y;
            }
            sum = s;
        }
    }

    public static void main(String[] args) throws Exception {
        int threads = args.length > 0 ? Integer.parseInt(args[0]) : 4;
        long per = args.length > 1 ? Long.parseLong(args[1]) : 50_000_000L;
        Worker[] ws = new Worker[threads];
        for (int i = 0; i < threads; i++) ws[i] = new Worker(per);
        long t0 = System.nanoTime();
        for (Worker w : ws) w.start();
        long sum = 0;
        for (Worker w : ws) { w.join(); sum += w.sum; }
        long t1 = System.nanoTime();
        double sec = (t1 - t0) / 1e9;
        System.out.println("case=t" + threads + " wall_ms=" + String.format("%.1f", sec * 1e3)
                + " million_allocs_per_sec=" + String.format("%.1f", threads * per / sec / 1e6)
                + " checksum=" + sum);
    }
}
