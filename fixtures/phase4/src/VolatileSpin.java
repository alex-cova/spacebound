/**
 * Cross-thread volatile publication: the writer publishes plain data then a
 * volatile flag; the reader spins on the flag with a bound (never hangs the
 * gate), joins, and checks the data. Guards against hoisting/fusing the
 * spin load out of the loop; the join orders the final assertions.
 */
public class VolatileSpin {
    static volatile boolean ready;
    static volatile long count;
    /** The reader sets it in its loop, so it always spins at least once. */
    static volatile boolean spinning;
    static int data;

    static class WriteTask implements Runnable {
        public void run() {
            while (!spinning) {
                Thread.onSpinWait();
            }
            data = 42;
            count = 7L;
            ready = true;
        }
    }

    public static void main(String[] args) throws Exception {
        data = 0;
        ready = false;
        count = 0L;
        Thread t = new Thread(new WriteTask(), "writer");
        t.start();
        int spins = 0;
        while (!ready) {
            spins++;
            spinning = true;
            if (spins > 100000000) {
                System.out.println("SPIN-TIMEOUT");
                return;
            }
        }
        t.join();
        System.out.println("data=" + data + " count=" + count);
        System.out.println("spun=" + (spins > 0));
    }
}
