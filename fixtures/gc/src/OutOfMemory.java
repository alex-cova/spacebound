import java.util.ArrayList;
import java.util.List;

// Run with SPACEBOUND_MAX_HEAP=64M, java -Xmx64m. An allocation that does not
// fit throws OutOfMemoryError before the constructor runs, the error can be
// caught, and the heap is usable again once the objects are dropped.
public class OutOfMemory {
    static int constructed;

    static final class Node {
        final Node next;
        long a, b;

        Node(Node next) {
            this.next = next;
            constructed++;
        }
    }

    static Node keep;
    static long returned;

    static void fill() {
        while (true) {
            Node n = new Node(keep);
            returned++;
            keep = n;
        }
    }

    static String round(int round) {
        constructed = 0;
        returned = 0;
        keep = null;
        try {
            fill();
            return "round " + round + " finished";
        } catch (OutOfMemoryError e) {
            long count = returned;
            boolean many = count > 100_000;
            keep = null;
            return "round " + round + " caught " + e.getClass().getName() + ": " + e.getMessage()
                    + ", constructed == returned " + (constructed == count) + ", many " + many;
        }
    }

    public static void main(String[] args) {
        for (int round = 1; round <= 2; round++) {
            String line = round(round);
            System.out.println(line);
        }
        // An array that cannot fit.
        try {
            long[] big = new long[100_000_000];
            System.out.println("big " + big.length);
        } catch (OutOfMemoryError e) {
            System.out.println("big array: " + e.getMessage());
        }
        // An object array that cannot fit.
        try {
            Object[] big = new Object[50_000_000];
            System.out.println("big " + big.length);
        } catch (OutOfMemoryError e) {
            System.out.println("big object array: " + e.getMessage());
        }
        // Recovered: a working set well below the limit.
        List<int[]> list = new ArrayList<>();
        for (int i = 0; i < 2_000; i++) {
            list.add(new int[1024]);
            if (list.size() > 500) {
                list.remove(0);
            }
        }
        System.out.println("recovered " + list.size());
    }
}
