/**
 * RT-009: loops and their collector polls.
 *
 *   int_array_sum     s += a[i] for i < a.length (bounds check per element)
 *   int_array_sum_n   the same for i < n, n passed in
 *   counted_sum       s += i * k, no memory access
 *   array_scale       a[i] = a[i] * 3 + 1
 *   short_inner_7     an inner loop of 7 turns in an outer loop (strip overhead)
 *   call_per_turn     a loop that calls a method with an entry check each turn
 *   gc_while_spinning System.gc() while another thread runs a counted loop:
 *                     the time until all threads stopped is in the pause
 *
 * Usage: Loops [turns]
 */
public class Loops {
    static volatile boolean stop;
    static volatile long sink;

    static int arraySum(int[] a) {
        int s = 0;
        for (int i = 0; i < a.length; i++) s += a[i];
        return s;
    }

    static int arraySumN(int[] a, int n) {
        int s = 0;
        for (int i = 0; i < n; i++) s += a[i];
        return s;
    }

    static long countedSum(int n, int k) {
        long s = 0;
        for (int i = 0; i < n; i++) s += (long) i * k;
        return s;
    }

    static void scale(int[] a) {
        for (int i = 0; i < a.length; i++) a[i] = a[i] * 3 + 1;
    }

    static long shortInner(int n) {
        long s = 0;
        for (int i = 0; i < n; i++) {
            for (int j = 0; j < 7; j++) s += i ^ j;
        }
        return s;
    }

    // Calls something, so it starts with the entry check.
    static int helper(int x) {
        return x < -1_000_000_000 ? Integer.toString(x).length() : x + 1;
    }

    static long callPerTurn(int n) {
        long s = 0;
        for (int i = 0; i < n; i++) s += helper(i);
        return s;
    }

    static long spin() {
        long s = 0;
        while (!stop) {
            for (int i = 0; i < 1_000_000_000; i++) s += i ^ (s >>> 3);
        }
        return s;
    }

    static void report(String name, long start, long turns, long checksum) {
        double ns = (System.nanoTime() - start) / (double) turns;
        System.out.printf("case=%s ns_per_turn=%.4f checksum=%d%n", name, ns, checksum);
    }

    public static void main(String[] args) throws Exception {
        int turns = args.length > 0 ? Integer.parseInt(args[0]) : 200_000_000;
        int[] a = new int[100_000];
        for (int i = 0; i < a.length; i++) a[i] = i * 7;
        int rounds = Math.max(1, turns / a.length);
        // Warm-up for HotSpot.
        for (int i = 0; i < 3; i++) {
            sink = arraySum(a) + arraySumN(a, a.length) + countedSum(1_000_000, 3) + shortInner(100_000) + callPerTurn(1_000_000);
            scale(a);
        }

        long start = System.nanoTime();
        long s = 0;
        for (int r = 0; r < rounds; r++) s += arraySum(a);
        report("int_array_sum", start, (long) rounds * a.length, s);

        start = System.nanoTime();
        s = 0;
        for (int r = 0; r < rounds; r++) s += arraySumN(a, a.length);
        report("int_array_sum_n", start, (long) rounds * a.length, s);

        start = System.nanoTime();
        report("counted_sum", start, turns, countedSum(turns, 3));

        start = System.nanoTime();
        for (int r = 0; r < rounds; r++) scale(a);
        report("array_scale", start, (long) rounds * a.length, arraySum(a));

        start = System.nanoTime();
        report("short_inner_7", start, (long) (turns / 7) * 7, shortInner(turns / 7));

        start = System.nanoTime();
        report("call_per_turn", start, turns / 4, callPerTurn(turns / 4));

        Thread spinner = new Thread(() -> sink = spin());
        spinner.start();
        Thread.sleep(50);
        long worst = 0;
        long total = 0;
        int gcs = 20;
        for (int i = 0; i < gcs; i++) {
            long t = System.nanoTime();
            System.gc();
            long took = System.nanoTime() - t;
            worst = Math.max(worst, took);
            total += took;
            Thread.sleep(5);
        }
        stop = true;
        spinner.join();
        System.out.printf("case=gc_while_spinning us_per_gc=%.1f us_worst=%.1f checksum=%d%n",
                total / 1000.0 / gcs, worst / 1000.0, gcs);
    }
}
