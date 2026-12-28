/** Small cross-class calls: static, private and never-overridden getters. */
public final class BenchCalls {
    public static void main(String[] args) {
        Vec v = new Vec(1, 2);
        long sum = 0;
        for (int i = 0; i < 100_000_000; i++) {
            sum += Ops.mix(v.x(), i) + v.y() + twice(i);
        }
        System.out.println(sum);
        System.gc();
    }

    private static int twice(int a) { return a * 2; }
}

final class Vec {
    private final int x, y;
    Vec(int x, int y) { this.x = x; this.y = y; }
    int x() { return x; }
    int y() { return y; }
}

final class Ops {
    static int mix(int a, int b) { return (a ^ b) & 0xffff; }
}
