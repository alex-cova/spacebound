import java.util.ArrayList;
import java.util.List;
import java.util.function.IntBinaryOperator;

/** Calls, fields, arrays, loops, handlers, monitors and traces, against the JVM. */
public final class Shapes {
    static int statics;
    static Object lock = new Object();
    int count;
    long total;

    static class Lazy {
        static final String value;
        static { System.out.println("init Lazy"); value = "lazy"; }
        static void touch() {}
    }

    synchronized void add(long x) { count++; total += x; }
    static synchronized int next() { return ++statics; }

    static int loops(int n) {
        int a = 0, b = 1;
        for (int i = 0; i < n; i++) { int t = a; a = b; b = t + b; }
        int k = n;
        do { a += k; } while (--k > 0);
        return a;
    }

    static String handlers(int[] data, int i, int d) {
        int step = 0;
        String seen = "none";
        try {
            step = 1;
            int v = data[i];
            step = 2;
            v /= d;
            step = 3;
            return "ok " + v;
        } catch (ArithmeticException e) {
            seen = "div " + e.getMessage();
        } catch (ArrayIndexOutOfBoundsException | NullPointerException e) {
            seen = e.getClass().getSimpleName() + " " + e.getMessage();
        } finally {
            statics += step;
        }
        return seen + " at " + step;
    }

    static int nested(int n) {
        int caught = 0;
        for (int i = 0; i < n; i++) {
            try {
                try {
                    if (i % 3 == 0) throw new IllegalStateException("a" + i);
                    if (i % 5 == 0) Object.class.cast(null).toString();
                } finally {
                    caught += 100;
                }
            } catch (IllegalStateException e) {
                caught += e.getMessage().length();
            } catch (RuntimeException e) {
                caught++;
            }
        }
        return caught;
    }

    static String switches(int x, String s) {
        String a = switch (x) { case 0 -> "zero"; case 1 -> "one"; case 2 -> "two"; default -> "many"; };
        String b = switch (x * 1000) { case -1000 -> "neg"; case 1000 -> "k"; case 2000000 -> "m"; default -> "?"; };
        int c = switch (s) { case "red" -> 1; case "green" -> 2; default -> 3; };
        return a + b + c;
    }

    static double floats(float f, double d, int n) {
        float x = f;
        double y = d;
        long z = 0;
        for (int i = 0; i < n; i++) { x = x * 1.5f + i; y = y / 1.25 - x; z += (long) y + (int) x; }
        return y + x + z % 7 + (x > y ? 1 : 0) + (Float.isNaN(x / x) ? 2 : 0) + (-x) + (-y);
    }

    static long arrays() {
        int[][] grid = new int[4][5];
        byte[] bytes = new byte[4];
        char[] chars = new char[4];
        long[] longs = new long[4];
        Object[] objects = new String[2];
        for (int i = 0; i < 4; i++) {
            grid[i][i] = i; bytes[i] = (byte) (i * 100); chars[i] = (char) (i - 1); longs[i] += i * 7L;
        }
        try { objects[0] = Integer.valueOf(1); } catch (ArrayStoreException e) { System.out.println(e.getMessage()); }
        long sum = 0;
        for (int i = 0; i < grid.length; i++) sum = sum * 31 + grid[i][i] + bytes[i] + chars[i] + longs[i]++;
        return sum + longs[3];
    }

    static void deep(int n, Object o) {
        if (n == 0) {
            o.hashCode();
            return;
        }
        deep(n - 1, o);
    }

    public static void main(String[] args) {
        System.out.println("before");
        Lazy.touch();
        System.out.println(Lazy.value);
        Shapes s = new Shapes();
        for (int i = 0; i < 1000; i++) { s.add(i); next(); }
        synchronized (lock) { s.add(statics); }
        System.out.println(s.count + " " + s.total + " " + statics);
        System.out.println(loops(0) + " " + loops(10) + " " + loops(40));
        int[] data = {10, 20};
        System.out.println(handlers(data, 0, 2));
        System.out.println(handlers(data, 0, 0));
        System.out.println(handlers(data, 5, 1));
        System.out.println(handlers(null, 0, 1));
        System.out.println(statics + " " + nested(31));
        for (int x = -1; x < 4; x++) System.out.println(switches(x, x == 0 ? "red" : x == 1 ? "green" : "x"));
        System.out.println(floats(0.1f, 100.5, 20));
        System.out.println(arrays());
        List<String> names = new ArrayList<>();
        for (int i = 0; i < 5; i++) names.add("n" + i);
        for (String name : names) System.out.print(name);
        System.out.println();
        IntBinaryOperator op = (a, b) -> a * 10 + b + s.count;
        System.out.println(op.applyAsInt(3, 4));
        long kept = 0;
        for (int i = 0; i < 200000; i++) {
            StringBuilder b = new StringBuilder().append(i);
            if (i % 1000 == 0) names.add(b.toString());
            kept += b.length();
        }
        System.gc();
        System.out.println(kept + " " + names.size() + " " + names.get(100));
        try {
            deep(3, null);
        } catch (NullPointerException e) {
            System.out.println(e.getMessage());
            for (StackTraceElement frame : e.getStackTrace()) {
                System.out.println(frame.getMethodName() + ":" + frame.getLineNumber());
            }
        }
        deep(2, null);
    }
}
