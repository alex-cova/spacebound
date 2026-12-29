// Optimizer-sensitive semantics: operations whose result is unused must still throw
// (division by zero, array load out of bounds, field load on null, arraylength on null,
// checkcast, negative array size); floating point must not be contracted into FMA;
// loops with int/long counters that wrap; x == x for NaN; Math.abs(MIN_VALUE); division
// by constant -1; loop-invariant code that throws only if the loop runs; identity of
// objects that do not escape (stack allocation candidates); and repeated loads after
// stores through aliases.
public class OptMisc {
    static volatile int VI;
    static volatile double VD;
    static int ri(int x) { VI = x; return VI; }
    static double rd(double x) { VD = x; return VD; }
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static class Box { int v; Box(int v) { this.v = v; } }
    static class Pair { Box a, b; }
    static int[] nullArr() { return null; }
    static Box nullBox() { return null; }

    @SuppressWarnings({"removal", "deprecation"})
    public static void main(String[] args) {
        int zero = ri(0);
        try { int unused = 5 / zero; p("unused div", "NOT THROWN"); } catch (ArithmeticException e) { p("unused div", "thrown"); }
        try { long unused = 5L % (long) zero; p("unused lrem", "NOT THROWN"); } catch (ArithmeticException e) { p("unused lrem", "thrown"); }
        int[] small = new int[2];
        try { int unused = small[ri(5)]; p("unused load", "NOT THROWN"); } catch (ArrayIndexOutOfBoundsException e) { p("unused load", e.getMessage()); }
        try { int unused = nullBox().v; p("unused getfield", "NOT THROWN"); } catch (NullPointerException e) { p("unused getfield", "thrown"); }
        try { int unused = nullArr().length; p("unused arraylength", "NOT THROWN"); } catch (NullPointerException e) { p("unused arraylength", "thrown"); }
        try { Object o = "s"; Integer unused = (Integer) o; p("unused checkcast", "NOT THROWN"); } catch (ClassCastException e) { p("unused checkcast", "thrown"); }
        try { int[] unused = new int[ri(-1)]; p("unused newarray", "NOT THROWN"); } catch (NegativeArraySizeException e) { p("unused newarray", e.getMessage()); }
        try { for (int i = 0; i < 3; i++) { int unused = i / zero; } p("loop unused div", "NOT THROWN"); } catch (ArithmeticException e) { p("loop unused div", "thrown"); }
        try { int s = 0; for (int i = 0; i < ri(0); i++) s += 10 / zero; p("invariant div in empty loop", "not thrown, correct " + s); } catch (ArithmeticException e) { p("invariant div in empty loop", "WRONGLY THROWN"); }
        try { int s = 0; Box nb = nullBox(); for (int i = 0; i < ri(0); i++) s += nb.v; p("invariant null load in empty loop", "not thrown, correct " + s); } catch (NullPointerException e) { p("invariant null load in empty loop", "WRONGLY THROWN"); }
        try { int s = 0; int[] nb = nullArr(); for (int i = 0; i < ri(3); i++) { s += i; if (i == 2) s += nb[0]; } p("late null in loop", "NOT THROWN"); } catch (NullPointerException e) { p("late null in loop", "thrown after partial work"); }

        double a = rd(0.1), b = rd(10), c = rd(-1);
        p("no fma a*b+c", (a * b + c) + " vs fma " + Math.fma(a, b, c));
        double x1 = rd(1.0 + Math.ulp(1.0)), y1 = rd(1.0 - Math.ulp(1.0));
        p("no fma x*y-1", (x1 * y1 - 1.0) + " vs fma " + Math.fma(x1, y1, -1.0));
        double[] va = new double[64], vb = new double[64];
        for (int i = 0; i < 64; i++) { va[i] = rd(1.0 / (i + 3)); vb[i] = rd((i + 3) * 1.0000001); }
        double dot = 0;
        for (int i = 0; i < 64; i++) dot += va[i] * vb[i];
        double dotFma = 0;
        for (int i = 0; i < 64; i++) dotFma = Math.fma(va[i], vb[i], dotFma);
        p("dot product", dot + " (fma version " + dotFma + ")");
        float fa = (float) rd(0.1), fb = (float) rd(10), fc = (float) rd(-1);
        p("float no fma", (fa * fb + fc) + " vs " + Math.fma(fa, fb, fc));
        double sumReassoc = rd(1e16) + rd(1.0) + rd(-1e16);
        p("no reassociation", sumReassoc);
        double nz = rd(-0.0);
        p("x+0.0 keeps -0.0? ", (nz + 0.0) + " " + (nz - 0.0) + " " + (nz * 1.0) + " " + (0.0 - nz));
        double nan = rd(Double.NaN);
        p("x==x NaN", (nan == nan) + " " + (nan != nan) + " " + !(nan < nan) + " " + (nan * 0 == 0));
        float fnan = (float) nan;
        p("float x==x NaN", (fnan == fnan) + " " + (fnan != fnan));

        int min = ri(Integer.MIN_VALUE);
        p("abs MIN", Math.abs(min) + " " + (Math.abs(min) < 0) + " " + Math.abs((long) min) + " " + Math.abs(ri(-5)));
        p("div by -1 const", (min / -1) + " " + (min % -1) + " " + ((long) min / -1));
        long lmin = (long) ri(1) << 63;
        p("long div by -1", (lmin / -1) + " " + (lmin % -1));

        int iters = 0;
        for (int i = ri(Integer.MAX_VALUE - 5); i > 0; i++) iters++;
        p("int counter wraps", iters);
        long liters = 0;
        for (long i = Long.MAX_VALUE - ri(3); i > 0; i++) liters++;
        p("long counter wraps", liters);
        int down = 0;
        for (int i = ri(Integer.MIN_VALUE + 2); i < 0; i--) down++;
        p("int counter wraps down", down);
        int sum = 0, start = ri(Integer.MAX_VALUE - 5), end = ri(Integer.MIN_VALUE + 5);
        for (int i = start; i != end; i++) { sum++; if (sum > 1000) break; }
        p("!= loop across overflow", sum);
        byte bcount = 0;
        int bl = 0;
        for (byte bi = ri(120) > 0 ? (byte) 120 : 0; bi > 0; bi++) { bl++; bcount = bi; }
        p("byte loop wraps", bl + " " + bcount);
        char ch = 0;
        int cl = 0;
        do { ch++; cl++; } while (ch != 0);
        p("char loop wraps", cl);
        long acc = 1;
        for (int i = 0; i < ri(70); i++) acc *= 3;
        p("long mul overflow loop", acc);
        int h = 0;
        for (int i = 0; i < ri(100000); i++) h = 31 * h + i;
        p("hash loop", h);
        int shifts = 0;
        for (int i = 0; i < ri(40); i++) shifts += (1 << i) >>> 31;
        p("shift loop", shifts);

        Box b1 = new Box(1), b2 = new Box(1);
        p("distinct non-escaping objects", (b1 == b2) + " " + (b1 != b2) + " " + (b1.v == b2.v));
        Box alias = b1;
        alias.v = 42;
        p("alias store visible", b1.v + " " + (alias == b1));
        Pair pr = new Pair();
        pr.a = new Box(5);
        pr.b = pr.a;
        pr.b.v = 6;
        p("field alias", pr.a.v + " " + (pr.a == pr.b));
        Box loopKeep = null;
        int same = 0;
        for (int i = 0; i < ri(5); i++) {
            Box fresh = new Box(i);
            if (fresh == loopKeep) same++;
            if (i % 2 == 0) loopKeep = fresh;
        }
        p("loop allocations distinct", same + " " + loopKeep.v);
        Object[] holder = new Object[1];
        Box escapes = new Box(7);
        holder[0] = escapes;
        p("escaped identity", (holder[0] == escapes) + " " + ((Box) holder[0]).v);
        Box s1 = make(3), s2 = make(3);
        p("factory results distinct", (s1 == s2) + " " + (s1.v + s2.v));
        Box local = new Box(10);
        Box[] arr = {local, new Box(10)};
        p("array of stack candidates", (arr[0] == local) + " " + (arr[1] == local) + " " + (arr[0].v == arr[1].v));
        int hc1 = System.identityHashCode(b1), hc2 = System.identityHashCode(b1);
        p("identityHashCode stable", hc1 == hc2);
        String str1 = new String("same"), str2 = new String("same");
        p("new String distinct", (str1 == str2) + " " + str1.equals(str2));
        Integer box1 = new Integer(5000 + ri(0)), box2 = 5000 + ri(0);
        p("boxes distinct", (box1 == box2) + " " + box1.equals(box2));
        int[] aliased = {1, 2};
        int[] alias2 = aliased;
        aliased[0] = 9;
        int r1 = alias2[0];
        alias2[0] = 11;
        p("array alias reload", r1 + " " + aliased[0]);
        p("integer overflow compare", (ri(Integer.MAX_VALUE) + 1 < ri(Integer.MAX_VALUE)) + " " + ((long) ri(Integer.MAX_VALUE) + 1 < ri(Integer.MAX_VALUE)));
        int xi = ri(Integer.MAX_VALUE);
        p("x*2/2 not simplified", (xi * 2 / 2) + " " + ((xi + 1) - 1) + " " + ((xi << 1) >> 1));
        p("unsigned compare trick", ((ri(-1) & 0xFFFFFFFFL) > 0) + " " + (Integer.compareUnsigned(ri(-1), 0) > 0));
    }
    static Box make(int v) { return new Box(v); }
}
