/** Leaf methods that the optimization IR covers, against the JVM. */
public final class LeafOps {
    private int field = 7;

    static int ints(int a, int b) {
        return ((a + b) * (a - b)) ^ (a << b) ^ (a >> b) ^ (a >>> b) | (a & -b);
    }
    static long longs(long a, long b, int n) {
        return ((a + b) * (a - b)) ^ (a << n) ^ (a >> n) ^ (a >>> n) | (a & -b);
    }
    static int narrows(int a) { return (byte) a + (short) a * 3 + (char) a * 5 + (int) ((long) a * a); }
    static boolean odd(int a) { return (a & 1) != 0; }
    static byte low(int a) { return (byte) a; }
    static char wide(int a) { return (char) a; }
    static int compare(long a, long b) { return a < b ? -1 : a == b ? 0 : 1; }
    static int sign(int a) { return a > 0 ? 1 : a < 0 ? -1 : 0; }
    static int max(int a, int b) { if (a >= b) return a; return b; }
    static Object first(Object a, Object b) { return a != null ? a : b; }
    static boolean same(Object a, Object b) { return a == b; }
    static int reuse(int a, long b) {
        int x = a;
        if (a > 0) { long y = b + 1; x += (int) y; } else { int z = a * 2; x -= z; }
        x++;
        return x;
    }
    int self(int a) { return a > 0 ? a : -a; }

    public static void main(String[] args) {
        int[] ints = {0, 1, -1, 2, 31, 32, 33, 63, 127, 128, 255, 32767, 32768, 65535, 65536,
            Integer.MAX_VALUE, Integer.MIN_VALUE};
        LeafOps self = new LeafOps();
        for (int a : ints) {
            System.out.println(narrows(a) + " " + odd(a) + " " + low(a) + " " + (int) wide(a)
                + " " + sign(a) + " " + self.self(a));
            for (int b : ints) {
                System.out.println(ints(a, b) + " " + longs(a * 1000003L, b, b) + " " + compare(a, b)
                    + " " + max(a, b) + " " + reuse(a, b));
            }
        }
        System.out.println(first(null, "b") + " " + first("a", "b") + " " + same("a", "a") + " " + same("a", null));
    }
}
