// Constant folding and IR cleanup (aimed at --java-ir, which folds integer constants and
// decided branches): every operand here is a compile-time-unknown-to-javac local with a
// constant value, so the folder sees constants that javac did not fold. Division by a
// constant zero must still throw at run time, MIN/-1 must wrap, shift counts must be
// masked, narrowing must truncate, side effects in decided conditions and in operands
// multiplied by zero must stay, and switch selection on constants must match.
public class OptFold {
    static int calls;
    static int effect(int v) { calls++; return v; }
    static void p(String k, Object v) { System.out.println(k + " = " + v); }

    public static void main(String[] args) {
        int zero = 0, one = 1, min = Integer.MIN_VALUE, m1 = -1, big = 0x7FFFFFFF;
        long lzero = 0, lmin = Long.MIN_VALUE, lm1 = -1;
        try { int r = one / zero; p("const 1/0", "NOT THROWN " + r); } catch (ArithmeticException e) { p("const 1/0", e.getMessage()); }
        try { int r = one % zero; p("const 1%0", "NOT THROWN " + r); } catch (ArithmeticException e) { p("const 1%0", e.getMessage()); }
        try { long r = 5L / lzero; p("const 5L/0", "NOT THROWN " + r); } catch (ArithmeticException e) { p("const 5L/0", e.getMessage()); }
        try { int r = 0 * (one / zero); p("0*(1/0)", "NOT THROWN " + r); } catch (ArithmeticException e) { p("0*(1/0)", "thrown"); }
        try { if (zero == 0) { int r = 7 / zero; p("decided branch div", "NOT THROWN " + r); } } catch (ArithmeticException e) { p("decided branch div", "thrown"); }
        boolean never = zero != 0;
        int deadDiv = never ? one / zero : 5;
        p("dead branch div not evaluated", deadDiv);
        p("MIN/-1", (min / m1) + " " + (min % m1) + " " + (lmin / lm1) + " " + (lmin % lm1));
        int c32 = 32, c33 = 33, cneg = -1, c64 = 64, c65 = 65;
        p("shift masks", (one << c32) + " " + (one << c33) + " " + (one << cneg) + " " + (m1 >>> c32) + " " + (m1 >> c33) + " " + (1L << c64) + " " + (1L << c65) + " " + (lm1 >>> c64) + " " + (1L << cneg));
        p("narrowing", (byte) (big) + " " + (short) big + " " + (char) (big) + "|" + (int) (char) big + " " + (byte) 200 + " " + (byte) (one * 200) + " " + (int) 3e9 + " " + (int) (one * 3e9) + " " + (long) (one * 1e30) + " " + (int) (zero / 0.0));
        p("overflow", (big + one) + " " + (big * 2) + " " + (min - one) + " " + (-min) + " " + Math.abs(min) + " " + (lmin - 1));
        calls = 0;
        int z = effect(5) * zero;
        int z2 = zero * effect(6);
        int z3 = effect(7) & 0;
        int z4 = effect(8) - effect(8);
        boolean b = effect(1) > 0 || effect(2) > 0;
        p("side effects kept", z + " " + z2 + " " + z3 + " " + z4 + " " + b + " calls=" + calls);
        calls = 0;
        if (effect(one) == 1) p("decided condition keeps call", "calls=" + calls);
        int sel = 3;
        String sw;
        switch (sel) { case 1: sw = "one"; break; case 3: sw = "three"; break; default: sw = "other"; }
        int sel2 = Integer.MIN_VALUE;
        String sw2 = switch (sel2) { case Integer.MIN_VALUE -> "min"; case 0 -> "zero"; default -> "d"; };
        p("constant switch", sw + " " + sw2);
        int acc = 0;
        for (int i = 0; i < 10; i++) { if (one == 1) acc += i; else acc -= 1000; }
        p("decided branch in loop", acc);
        int x = one;
        x = x << 31;
        x = x >> 31;
        x = x >>> 28;
        p("shift chain", x);
        int y = big;
        y += 1;
        y -= 1;
        p("add/sub chain wraps", y + " " + ((big + 1) - 1) + " " + ((big + 1) > big));
        int q = min;
        p("neg/abs folding", (-q) + " " + (q == -q) + " " + (q / 2) + " " + (q >> 1) + " " + (q % 2) + " " + (-7 / 2) + " " + (-7 >> 1) + " " + (-7 % 2));
        long lx = one;
        lx <<= 63;
        p("long sign bit", lx + " " + (lx >> 63) + " " + (lx >>> 63) + " " + (lx / -1) + " " + (lx == lmin));
        char ch = (char) m1;
        ch += one;
        p("char wrap", (int) ch);
        short sh = (short) big;
        p("short from big", sh + " " + (short) (sh * sh));
        int cmp = Integer.compare(min, big) + Long.compare(lmin, 0) + Integer.signum(min);
        p("compare folding", cmp);
        double dz = zero;
        p("double div zero no throw", (one / dz) + " " + (zero / dz) + " " + (-one / dz));
        p("int to float rounding", (float) (big) + " " + (double) (big) + " " + (float) (16777217 * one));
        p("unsigned", Integer.toUnsignedString(m1) + " " + Integer.divideUnsigned(m1, 2) + " " + Long.remainderUnsigned(lm1, 10));
    }
}
