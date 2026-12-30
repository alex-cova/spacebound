import java.util.ArrayList;
import java.util.List;

/**
 * Deep recursion on new threads: the default stack holds 16,000 frames, an
 * explicit stack size is honored, and StackOverflowError on a worker is
 * catchable. Collections run while the deep stacks hold references.
 * The depths stay below what HotSpot's interpreter reaches with its default
 * 2 MiB stack (about 17,600 frames of plain()), so the JVM side passes even
 * before the JIT compiles anything; 16,000 is beyond what the old 512 KiB
 * macOS default gave at -O2 (about 14,700).
 */
public class ThreadStacks {
    static final class Node {
        final int value;
        final Node next;
        Node(int value, Node next) {
            this.value = value;
            this.next = next;
        }
    }

    // Allocates in every frame: one object stays in the frame, one escapes to
    // the list, so a collection scans the whole stack and moves what it can.
    static long allocating(int n, List<Node> kept) {
        Node local = new Node(n, null);
        if (n == 0) {
            return local.value;
        }
        if (n % 64 == 0) {
            kept.add(new Node(n, kept.isEmpty() ? null : kept.get(kept.size() - 1)));
        }
        return local.value + allocating(n - 1, kept);
    }

    static int plain(int n) {
        return n == 0 ? 0 : 1 + plain(n - 1);
    }

    static int depth;

    static void forever() {
        depth++;
        forever();
    }

    static String overflow() {
        depth = 0;
        try {
            forever();
            return "no overflow";
        } catch (StackOverflowError e) {
            // The thread can still call after the throw.
            return "caught " + e.getClass().getName() + " deep=" + (depth > 1000) + " after=" + plain(1000);
        }
    }

    static String run(Thread t, String[] out) throws InterruptedException {
        t.start();
        t.join();
        return out[0];
    }

    public static void main(String[] args) throws Exception {
        String[] out = new String[1];

        out[0] = "not run";
        System.out.println("default, allocating 5000: " + run(new Thread(() -> {
            List<Node> kept = new ArrayList<>();
            long sum = allocating(5000, kept);
            int chain = 0;
            for (Node n = kept.isEmpty() ? null : kept.get(kept.size() - 1); n != null; n = n.next) {
                chain++;
            }
            out[0] = "sum=" + sum + " kept=" + kept.size() + " chain=" + chain;
        }), out));

        out[0] = "not run";
        System.out.println("size 0, 16000: " + run(new Thread(null, () -> out[0] = "depth=" + plain(16000), "zero", 0), out));

        out[0] = "not run";
        System.out.println("size -1, 16000: " + run(new Thread(null, () -> out[0] = "depth=" + plain(16000), "neg", -1), out));

        out[0] = "not run";
        System.out.println("64 MiB, 300000: "
                + run(new Thread(null, () -> out[0] = "depth=" + plain(300000), "big", 64L << 20), out));

        out[0] = "not run";
        Thread built = Thread.ofPlatform().stackSize(64L << 20).unstarted(() -> out[0] = "depth=" + plain(300000));
        System.out.println("builder 64 MiB, 300000: " + run(built, out));

        out[0] = "not run";
        System.out.println("overflow: " + run(new Thread(() -> out[0] = overflow()), out));

        // Several deep threads at once, while they allocate.
        Thread[] ts = new Thread[4];
        long[] sums = new long[ts.length];
        for (int i = 0; i < ts.length; i++) {
            int k = i;
            ts[i] = new Thread(() -> sums[k] = allocating(4000 + k, new ArrayList<>()));
            ts[i].start();
        }
        for (Thread t : ts) {
            t.join();
        }
        for (int i = 0; i < ts.length; i++) {
            System.out.println("together " + i + ": sum=" + sums[i]);
        }
    }
}
