/** Cross-thread volatile publication (differential-harness row, gated here). */
public class VolatilePub {
    static volatile boolean ready = false;
    static int data = 0;

    public static void main(String[] args) throws Exception {
        Thread writer = new Thread(() -> {
            data = 42;
            ready = true;
        });
        Thread reader = new Thread(() -> {
            while (!ready) {
                Thread.onSpinWait();
            }
            System.out.println("data=" + data);
        });
        reader.start();
        writer.start();
        writer.join();
        reader.join();
    }
}
