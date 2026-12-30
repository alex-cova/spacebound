// Recursion depth before StackOverflowError on the main thread and on a new
// Thread (default stack size), plus a Thread created with an explicit
// stackSize of 8 MiB and of 64 MiB. Usage: StackDepth
public class StackDepth {
    static int depth;

    static void down(long a, long b) {
        depth++;
        down(a + 1, b ^ a);
    }

    static int measure() {
        depth = 0;
        try {
            down(1, 2);
        } catch (StackOverflowError e) {
            return depth;
        }
        return -1;
    }

    public static void main(String[] args) throws Exception {
        System.out.println("case=main depth=" + measure());
        int[] out = new int[1];
        Thread t = new Thread(() -> out[0] = measure());
        t.start();
        t.join();
        System.out.println("case=worker_default depth=" + out[0]);
        Thread big = new Thread(null, () -> out[0] = measure(), "big", 8L << 20);
        big.start();
        big.join();
        System.out.println("case=worker_stacksize_8m depth=" + out[0]);
        Thread huge = new Thread(null, () -> out[0] = measure(), "huge", 64L << 20);
        huge.start();
        huge.join();
        System.out.println("case=worker_stacksize_64m depth=" + out[0]);
    }
}
