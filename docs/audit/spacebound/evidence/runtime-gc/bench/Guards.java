// Cost of class-initialization guards on calls inside a class that has a
// static initializer. Usage: Guards <iterations>
// Guards has <clinit> (INIT), NoInit has none; both recurse 100 levels with
// invokestatic of their own method. On the JVM neither call needs a check:
// a class whose static method runs is initialized (or being initialized by
// the running thread).
public class Guards {
    static final Object INIT = new Object();

    static int down(int d) {
        return d == 0 ? 0 : down(d - 1) + 1;
    }

    static int leaf(int x) {
        return x + 1;
    }

    public static void main(String[] args) {
        int n = args.length > 0 ? Integer.parseInt(args[0]) : 1_000_000;
        long t0 = System.nanoTime();
        long a = 0;
        for (int i = 0; i < n; i++) a += down(100);
        long t1 = System.nanoTime();
        System.out.println("case=recursion_class_with_clinit ns_per_level=" + String.format("%.3f", (t1 - t0) / (100.0 * n)) + " checksum=" + a);
        t0 = System.nanoTime();
        long b = 0;
        for (int i = 0; i < n; i++) b += NoInit.down(100);
        t1 = System.nanoTime();
        System.out.println("case=recursion_class_without_clinit ns_per_level=" + String.format("%.3f", (t1 - t0) / (100.0 * n)) + " checksum=" + b);
        long m = 100L * n;
        t0 = System.nanoTime();
        int c = 0;
        for (long i = 0; i < m; i++) c = leaf(c);
        t1 = System.nanoTime();
        System.out.println("case=leaf_call_own_class_with_clinit ns_per_call=" + String.format("%.3f", (t1 - t0) / (double) m) + " checksum=" + c);
        t0 = System.nanoTime();
        int d = 0;
        for (long i = 0; i < m; i++) d = NoInit.leaf(d);
        t1 = System.nanoTime();
        System.out.println("case=leaf_call_other_class_without_clinit ns_per_call=" + String.format("%.3f", (t1 - t0) / (double) m) + " checksum=" + d);
    }
}

final class NoInit {
    static int down(int d) {
        return d == 0 ? 0 : down(d - 1) + 1;
    }

    static int leaf(int x) {
        return x + 1;
    }
}
