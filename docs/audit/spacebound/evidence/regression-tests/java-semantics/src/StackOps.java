// Operand-stack shapes javac emits for value-producing assignments: dup_x1, dup_x2,
// dup2, dup2_x1 and dup2_x2 over int/long/double fields, statics and arrays (a[i]++,
// x = a[i] = v, o.l += v as an expression, chained assignments), pop2 of long results,
// swap via string concat of longs, and long/double values passed through many slots.
public class StackOps {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static long sl = 5;
    static double sd = 1.5;
    long lf = 10;
    double df = 2.5;
    int ifl = 3;
    static long sum(long a, double b, int c, long d, double e, float f, long g, int h, double i, long j) {
        return a + (long) b + c + d + (long) e + (long) f + g + h + (long) i + j;
    }
    static long ret(long x) { return x; }

    public static void main(String[] args) {
        int[] ia = {1, 2, 3};
        long[] la = {100, 200, 300};
        double[] da = {0.5, 1.5};
        int i = 1;
        int v1 = ia[i]++;
        int v2 = ++ia[i];
        long v3 = la[i]++;
        long v4 = ++la[i];
        long v5 = la[0] += 7;
        double v6 = da[1]++;
        double v7 = da[0] *= 3;
        p("array incr", v1 + " " + v2 + " " + v3 + " " + v4 + " " + v5 + " " + v6 + " " + v7 + " " + java.util.Arrays.toString(ia) + java.util.Arrays.toString(la) + java.util.Arrays.toString(da));
        long v8 = la[2] = 9L;
        double v9 = da[1] = -0.0;
        int v10 = ia[0] = 42;
        p("array assign value", v8 + " " + v9 + " " + v10);
        StackOps o = new StackOps();
        long f1 = o.lf++;
        long f2 = ++o.lf;
        long f3 = o.lf += 100;
        double f4 = o.df++;
        double f5 = o.df = 7.25;
        int f6 = o.ifl++ + o.ifl++;
        p("field incr", f1 + " " + f2 + " " + f3 + " " + f4 + " " + f5 + " " + f6 + " " + o.lf + " " + o.df + " " + o.ifl);
        long s1 = sl++;
        long s2 = sl += 10;
        double s3 = sd--;
        double s4 = sd = sd * 4;
        p("static incr", s1 + " " + s2 + " " + s3 + " " + s4 + " " + sl + " " + sd);
        long a, b, c;
        a = b = c = ret(1L << 40);
        double x, y;
        x = y = 3.75;
        p("chained", a + " " + b + " " + c + " " + x + " " + y);
        ret(5);
        Math.max(1L, 2L);
        p("pop2 discard", "ok");
        long big = Long.MIN_VALUE;
        double dd = Double.MAX_VALUE;
        p("concat longs", "" + big + dd + big + i + dd);
        p("many slots", sum(1, 2.9, 3, 4, 5.5, 6.5f, 7, 8, 9.99, 10));
        long[][] l2 = {{1, 2}, {3, 4}};
        long v11 = l2[1][0]++;
        l2[0][1] += l2[1][1]--;
        p("2d long", v11 + " " + l2[0][1] + " " + l2[1][0] + " " + l2[1][1]);
        char[] ca = {'a'};
        char c1 = ca[0]++;
        p("char array incr", c1 + " " + ca[0]);
        byte[] ba = {127};
        int b1 = ba[0]++;
        p("byte array incr wraps", b1 + " " + ba[0]);
        Long boxed = 5L;
        long ub = boxed++;
        p("boxed long incr", ub + " " + boxed);
        long t = 1;
        t = t++ + t++ * ++t;
        p("long postfix mix", t);
        double z = 0.1;
        z += z++ - --z;
        p("double postfix mix", z);
    }
}
