// Loops that LLVM may vectorize or strip bounds checks from: conversions with
// NaN and out-of-range inputs, shifts with counts past the width, byte/short/char
// arithmetic, float and double min/max/abs with NaN and signed zeros, integer
// reductions that overflow, off-by-one and overflowing indexes, and loops that
// change the array or its bound while running.
public class OptLoops {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static volatile int N = 4096;
    static long h(long[] a) { long r = 0; for (long v : a) r = r * 31 + v; return r; }
    static long hi(int[] a) { long r = 0; for (int v : a) r = r * 31 + v; return r; }

    static float[] floats(int n) { float[] a = new float[n]; for (int i = 0; i < n; i++) a[i] = special(i); return a; }
    static float special(int i) {
        float[] s = {Float.NaN, Float.POSITIVE_INFINITY, Float.NEGATIVE_INFINITY, 0.0f, -0.0f, 1.5f, -1.5f, 3e9f, -3e9f, 1e20f, 65536.5f, -32769.0f, 127.9f, -128.9f};
        return i % 3 == 0 ? s[(i / 3) % s.length] : (i - 2000) * 1234.567f;
    }
    static double[] doubles(int n) { double[] a = new double[n]; float[] f = floats(n); for (int i = 0; i < n; i++) a[i] = i % 5 == 0 ? 1e19 * (i % 2 == 0 ? 1 : -1) : f[i]; return a; }

    static void f2i(float[] a, int[] out) { for (int i = 0; i < a.length; i++) out[i] = (int) a[i]; }
    static void f2l(float[] a, long[] out) { for (int i = 0; i < a.length; i++) out[i] = (long) a[i]; }
    static void d2i(double[] a, int[] out) { for (int i = 0; i < a.length; i++) out[i] = (int) a[i]; }
    static void d2l(double[] a, long[] out) { for (int i = 0; i < a.length; i++) out[i] = (long) a[i]; }
    static void f2b(float[] a, byte[] out) { for (int i = 0; i < a.length; i++) out[i] = (byte) a[i]; }
    static void f2c(float[] a, char[] out) { for (int i = 0; i < a.length; i++) out[i] = (char) a[i]; }
    static void f2s(float[] a, short[] out) { for (int i = 0; i < a.length; i++) out[i] = (short) a[i]; }
    static void shl(int[] a, int[] s, int[] out) { for (int i = 0; i < a.length; i++) out[i] = a[i] << s[i]; }
    static void shr(int[] a, int[] s, int[] out) { for (int i = 0; i < a.length; i++) out[i] = a[i] >> s[i]; }
    static void ushr(int[] a, int[] s, int[] out) { for (int i = 0; i < a.length; i++) out[i] = a[i] >>> s[i]; }
    static void shlConst(int[] a, int s, int[] out) { for (int i = 0; i < a.length; i++) out[i] = a[i] << s; }
    static void lshl(long[] a, int[] s, long[] out) { for (int i = 0; i < a.length; i++) out[i] = a[i] << s[i]; }
    static void lushr(long[] a, int[] s, long[] out) { for (int i = 0; i < a.length; i++) out[i] = a[i] >>> s[i]; }
    static void bytes(byte[] a, byte[] b, byte[] out) { for (int i = 0; i < a.length; i++) out[i] = (byte) ((a[i] >>> 3) + (b[i] >> 2) * a[i]); }
    static void shorts(short[] a, short[] b, short[] out) { for (int i = 0; i < a.length; i++) out[i] = (short) ((a[i] >>> 1) ^ (b[i] * 3)); }
    static int sumBytes(byte[] a) { int s = 0; for (byte v : a) s += v; return s; }
    static int sumChars(char[] a) { int s = 0; for (char v : a) s += v; return s; }
    static long sumInts(int[] a) { long s = 0; for (int v : a) s += v; return s; }
    static int sumIntsInt(int[] a) { int s = 0; for (int v : a) s += v * v; return s; }
    static float sumFloats(float[] a) { float s = 0; for (float v : a) s += v; return s; }
    static double dot(double[] a, double[] b) { double s = 0; for (int i = 0; i < a.length; i++) s += a[i] * b[i]; return s; }
    static float maxf(float[] a) { float m = Float.NEGATIVE_INFINITY; for (float v : a) m = Math.max(m, v); return m; }
    static float minf(float[] a) { float m = Float.POSITIVE_INFINITY; for (float v : a) m = Math.min(m, v); return m; }
    static double maxd(double[] a) { double m = Double.NEGATIVE_INFINITY; for (double v : a) m = Math.max(m, v); return m; }
    static double mind(double[] a) { double m = Double.POSITIVE_INFINITY; for (double v : a) m = Math.min(m, v); return m; }
    static int ternMax(float[] a) { float m = a[0]; for (float v : a) m = v > m ? v : m; return Float.floatToRawIntBits(m); }
    static void absd(double[] a, double[] out) { for (int i = 0; i < a.length; i++) out[i] = Math.abs(a[i]); }
    static void maxArr(float[] a, float[] b, float[] out) { for (int i = 0; i < a.length; i++) out[i] = Math.max(a[i], b[i]); }
    static void minArr(float[] a, float[] b, float[] out) { for (int i = 0; i < a.length; i++) out[i] = Math.min(a[i], b[i]); }
    static void divConst(int[] a, int[] out) { for (int i = 0; i < a.length; i++) out[i] = a[i] / -1 + a[i] % -1 + a[i] / 7 + a[i] % -16; }

    static String index(String name, Runnable r) {
        try { r.run(); return name + " ran"; }
        catch (RuntimeException e) { return name + " " + e.getClass().getSimpleName() + " " + e.getMessage(); }
    }

    static int[] shared = new int[16];
    static int written;

    public static void main(String[] args) {
        int n = N;
        float[] fa = floats(n);
        double[] da = doubles(n);
        int[] oi = new int[n];
        long[] ol = new long[n];
        byte[] ob = new byte[n];
        char[] oc = new char[n];
        short[] os = new short[n];
        for (int rep = 0; rep < 3; rep++) {
            f2i(fa, oi); p("f2i", hi(oi));
            f2l(fa, ol); p("f2l", h(ol));
            d2i(da, oi); p("d2i", hi(oi));
            d2l(da, ol); p("d2l", h(ol));
            f2b(fa, ob); p("f2b", java.util.Arrays.hashCode(ob));
            f2c(fa, oc); p("f2c", java.util.Arrays.hashCode(oc));
            f2s(fa, os); p("f2s", java.util.Arrays.hashCode(os));
        }
        int[] ia = new int[n], sh = new int[n], out = new int[n];
        long[] la = new long[n], lout = new long[n];
        byte[] ba = new byte[n], bb = new byte[n], bout = new byte[n];
        short[] sa = new short[n], sb = new short[n], sout = new short[n];
        char[] ca = new char[n];
        for (int i = 0; i < n; i++) {
            ia[i] = i * 0x9E3779B9; sh[i] = i % 131 - 65; la[i] = ia[i] * 0x100000001B3L;
            ba[i] = (byte) (i * 37); bb[i] = (byte) (i * 91 + 7); sa[i] = (short) (i * 7919); sb[i] = (short) -i; ca[i] = (char) (i * 16001);
        }
        shl(ia, sh, out); p("shl", hi(out));
        shr(ia, sh, out); p("shr", hi(out));
        ushr(ia, sh, out); p("ushr", hi(out));
        shlConst(ia, 33 + n - 4096, out); p("shl 33", hi(out));
        shlConst(ia, -1, out); p("shl -1", hi(out));
        lshl(la, sh, lout); p("lshl", h(lout));
        lushr(la, sh, lout); p("lushr", h(lout));
        bytes(ba, bb, bout); p("bytes", java.util.Arrays.hashCode(bout));
        shorts(sa, sb, sout); p("shorts", java.util.Arrays.hashCode(sout));
        divConst(ia, out); p("div const", hi(out));
        p("sums", sumBytes(ba) + " " + sumChars(ca) + " " + sumInts(ia) + " " + sumIntsInt(ia));
        float[] small = new float[1001];
        for (int i = 0; i < small.length; i++) small[i] = 0.1f * i + 1e7f * (i % 2 == 0 ? 1 : -1);
        p("float sum order", sumFloats(small) + " " + sumFloats(fa));
        double[] dx = new double[777], dy = new double[777];
        for (int i = 0; i < 777; i++) { dx[i] = 1.0 / (i + 1); dy[i] = (i % 7) * 1e15 - 3e15; }
        p("dot", dot(dx, dy));
        p("max/min float", maxf(fa) + " " + minf(fa) + " " + Float.floatToRawIntBits(maxf(new float[]{-0.0f, 0.0f, -0.0f, -0.0f, -0.0f})) + " " + Float.floatToRawIntBits(minf(new float[]{0.0f, -0.0f, 0.0f, 0.0f, 0.0f})) + " " + maxf(new float[]{1, 2, 3, 4, 5, 6, 7, 8, Float.NaN, 9, 10, 11, 12, 13, 14, 15, 16}));
        p("max/min double", maxd(da) + " " + mind(da) + " " + Double.doubleToRawLongBits(maxd(new double[]{-0.0, -0.0, 0.0, -0.0})) + " " + mind(new double[]{5, 4, 3, 2, 1, 0, Double.NaN, -1, -2, -3}));
        p("ternary max with NaN", ternMax(fa) + " " + ternMax(new float[]{-0.0f, 0.0f, Float.NaN, 1, 2}));
        double[] dabs = new double[n];
        absd(da, dabs);
        long ha = 0;
        for (double v : dabs) ha = ha * 31 + Double.doubleToLongBits(v);
        p("abs", ha);
        float[] fb = new float[n], fo = new float[n];
        for (int i = 0; i < n; i++) fb[i] = fa[(i * 7 + 3) % n];
        maxArr(fa, fb, fo); p("max arrays", java.util.Arrays.hashCode(fo));
        minArr(fa, fb, fo); p("min arrays", java.util.Arrays.hashCode(fo));

        int[] a = new int[100];
        p("le bound", index("i<=length", () -> { for (int i = 0; i <= a.length; i++) a[i] = i; }) + " last=" + a[99]);
        p("down to -1", index("i>=-1", () -> { for (int i = a.length - 1; i >= -1; i--) a[i] = -i; }) + " first=" + a[1]);
        p("offset overflow", index("i+MAX", () -> { for (int i = 0; i < 10; i++) a[i + Integer.MAX_VALUE - 5] = 1; }));
        p("scaled index wraps", index("i*65536*65536", () -> { for (int i = 0; i < 10; i++) a[i * 65536 * 65536] = i; }) + " a0=" + a[0]);
        p("shifted index", index("(i<<31)>>>31", () -> { for (int i = 0; i < 10; i++) a[(i << 31) >>> 31]++; }) + " a1=" + a[1]);
        p("strided", index("stride 3", () -> { for (int i = 1; i < 200; i += 3) a[i] += 1; }) + " sum=" + sumInts(a));
        p("huge stride", index("stride", () -> { for (int i = 0; i >= 0 && i < 50; i += 1 << 30) a[i]++; }) + " a0=" + a[0]);
        int[] grow = new int[8];
        int[][] holder = {grow};
        p("array replaced in loop", index("reassigned", () -> {
            int[] cur = holder[0];
            for (int i = 0; i < cur.length; i++) {
                cur[i] = i;
                if (i == 4) cur = new int[5];
            }
            holder[0] = cur;
        }) + " " + java.util.Arrays.toString(holder[0]) + " " + java.util.Arrays.toString(grow));
        p("field array replaced", index("field", () -> {
            shared = new int[16];
            for (int i = 0; i < shared.length; i++) {
                shared[i] = i;
                if (i == 7) shared = new int[3];
                written = i;
            }
        }) + " written=" + written + " len=" + shared.length);
        int total = 0;
        int bound = 1000;
        for (int i = 0; i < bound; i++) { total++; if (i == 10) bound = 20; }
        p("bound changes", total);
        long count = 0;
        for (int i = Integer.MAX_VALUE - 1000; i < Integer.MAX_VALUE; i++) count += i;
        p("near MAX", count);
        long lc = 0;
        for (long i = Long.MIN_VALUE; i < Long.MIN_VALUE + 1000; i++) lc += i;
        p("near MIN long", lc);
        int k = 0;
        for (int i = 0; i < 100 && k < 1000; i += 7) k += i;
        p("two conditions", k);
    }
}
