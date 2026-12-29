// Exception throw/catch cost. Usage: Exceptions <iterations>
// For depth 10 and 50: a recursion that throws at the bottom and is caught at
// the top. Cases:
//   nothrow   same recursion, returns normally (baseline for the calls)
//   new       throws a new exception (stack trace filled by the constructor)
//   stackless throws a new exception built with writableStackTrace=false
//   prealloc  rethrows one preallocated exception
public class Exceptions {
    static final class Traced extends RuntimeException {
        Traced() { super("traced"); }
    }

    static final class Stackless extends RuntimeException {
        Stackless() { super("stackless", null, false, false); }
    }

    static final RuntimeException PRE = new Traced();

    static int nothrow(int d) {
        if (d == 0) return 1;
        return nothrow(d - 1) + 1;
    }

    static int traced(int d) {
        if (d == 0) throw new Traced();
        return traced(d - 1) + 1;
    }

    static int stackless(int d) {
        if (d == 0) throw new Stackless();
        return stackless(d - 1) + 1;
    }

    static int prealloc(int d) {
        if (d == 0) throw PRE;
        return prealloc(d - 1) + 1;
    }

    static int run(int kind, int d) {
        switch (kind) {
            case 0: return nothrow(d);
            case 1: return traced(d);
            case 2: return stackless(d);
            default: return prealloc(d);
        }
    }

    public static void main(String[] args) {
        int n = args.length > 0 ? Integer.parseInt(args[0]) : 100_000;
        String[] names = {"nothrow", "new", "stackless", "prealloc"};
        for (int depth : new int[] {10, 50}) {
            for (int kind = 0; kind < 4; kind++) {
                long caught = 0;
                long acc = 0;
                long t0 = System.nanoTime();
                for (int i = 0; i < n; i++) {
                    try {
                        acc += run(kind, depth);
                    } catch (RuntimeException e) {
                        caught++;
                    }
                }
                long t1 = System.nanoTime();
                System.out.println("case=" + names[kind] + "_d" + depth + " ns_per_iter="
                        + String.format("%.1f", (t1 - t0) / (double) n) + " caught=" + caught + " checksum=" + acc);
            }
        }
    }
}
