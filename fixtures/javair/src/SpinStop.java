/**
 * Threads that spin in loops without calls while the main thread allocates,
 * so every collection has to stop them at a poll: a strip-mined counted loop,
 * a loop over an array, and a loop whose every turn calls a method with an
 * entry check. Under SPACEBOUND_GC_STRESS a missing poll in `counted` or
 * `calling` stops the program: the collection gives up on them ("did not
 * stop") and aborts. Built with SPACEBOUND_STRIP_LENGTH=10^15 it does.
 */
public class SpinStop {
    static volatile boolean stop;
    static final long[] results = new long[3];

    // Runs until stop: only the poll at the end of each strip lets a
    // collection in.
    static long counted(int[] a) {
        long s = 0;
        for (long i = 0; i < Long.MAX_VALUE && !stop; i++) s += i & a[(int) i & 7];
        return s;
    }

    static long strided() {
        long s = 0;
        int[] a = new int[100_000];
        for (int round = 0; !stop; round++) {
            for (int i = 0; i < a.length; i++) s += a[i] += round;
        }
        return s;
    }

    static int helper(int x) {
        return x < 0 ? Integer.toString(x).length() : x + 1;
    }

    static long calling() {
        long s = 0;
        while (!stop) s += helper((int) s);
        return s;
    }

    static long inner(int[] a) {
        long s = 0;
        for (int round = 0; !stop; round++) {
            for (int i = 0; i < 200_000_000; i++) s += a[i & 7] ^ i;
        }
        return s;
    }

    public static void main(String[] args) throws Exception {
        int[] a = {1, 2, 3, 4, 5, 6, 7, 8};
        Thread[] threads = {
            new Thread(() -> results[0] = counted(a) + inner(a)),
            new Thread(() -> results[1] = strided()),
            new Thread(() -> results[2] = calling()),
        };
        for (Thread t : threads) t.start();
        long kept = 0;
        Object[] keep = new Object[64];
        for (int i = 0; i < 400_000; i++) {
            keep[i & 63] = new int[16];
            kept += ((int[]) keep[(i * 7) & 63]) == null ? 0 : 1;
        }
        stop = true;
        for (Thread t : threads) t.join();
        System.out.println("done " + (kept > 0) + " " + (results[1] >= 0));
    }
}
