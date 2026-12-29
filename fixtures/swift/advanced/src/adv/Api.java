package adv;
public class Api {
    public static int apply(IntOp op, int a, int b) { return op.apply(a, b); }
    public static String useAdder(Adder a, int x) {
        return a.label("x") + ":" + a.add(x, x) + ":" + a.twice(x);
    }
    public static String greet(java.util.function.Function<String, String> f, String x) {
        return f.apply(x);
    }
    public static void run(Runnable r) { r.run(); }
    public static long sleep(long ms) throws InterruptedException {
        long started = System.nanoTime();
        Thread.sleep(ms);
        return (System.nanoTime() - started) / 1000000L;
    }
    public static int twice(int x) { return x * 2; }
    public static String useGreeter(Greeter g, String name) {
        return g.greet(name) + ":" + g.count(3) + ":" + g.fixed();
    }
    public static void collect() {
        for (int i = 0; i < 4; i++) {
            byte[] junk = new byte[1 << 20];
            if (junk.length == 0) System.out.println("unreachable");
        }
        System.gc();
    }
}
