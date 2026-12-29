// Allocation throughput. Usage: AllocLoop <count> <mode>
//   escape16: new Point(int,int) (8-byte header + 8 = 16 bytes) stored into a
//             1024-slot ring, so it reaches the heap and dies 1024 iterations later.
//   escape24: new Node(Object,Object) (8 + 16 = 24 bytes, a 32-byte cell).
//   escape24c: as escape24 with the static field read hoisted out of the loop.
//   local:    new Point used only inside the loop body (escape analysis case).
// Prints ns per allocation measured with System.nanoTime around the loop.
public class AllocLoop {
    static final class Point {
        int x, y;
        Point(int x, int y) { this.x = x; this.y = y; }
    }

    static final class Node {
        Object a, b;
        Node(Object a, Object b) { this.a = a; this.b = b; }
    }

    static final Object CONST = new Object();

    public static void main(String[] args) {
        long n = args.length > 0 ? Long.parseLong(args[0]) : 100_000_000L;
        String mode = args.length > 1 ? args[1] : "escape16";
        Object[] ring = new Object[1024];
        long sum = 0;
        long t0 = System.nanoTime();
        if (mode.equals("escape16")) {
            for (long i = 0; i < n; i++) {
                Point p = new Point((int) i, (int) (i >>> 3));
                ring[(int) (i & 1023)] = p;
                sum += p.y;
            }
        } else if (mode.equals("escape24")) {
            // Reads the static CONST in the loop: a class-initialization guard per iteration.
            for (long i = 0; i < n; i++) {
                Node p = new Node(CONST, ring);
                ring[(int) (i & 1023)] = p;
                sum += (i & 7);
            }
        } else if (mode.equals("escape24c")) {
            // Same allocation, with the static read hoisted by hand.
            Object c = CONST;
            for (long i = 0; i < n; i++) {
                Node p = new Node(c, ring);
                ring[(int) (i & 1023)] = p;
                sum += (i & 7);
            }
        } else {
            for (long i = 0; i < n; i++) {
                Point p = new Point((int) i, (int) (i >>> 3));
                sum += p.x + p.y;
            }
        }
        long t1 = System.nanoTime();
        double ns = (t1 - t0) / (double) n;
        System.out.println("mode=" + mode + " n=" + n + " ns_per_alloc=" + String.format("%.3f", ns)
                + " allocs_per_sec=" + String.format("%.0f", 1e9 / ns) + " checksum=" + sum + " ring=" + (ring[5] != null));
    }
}
