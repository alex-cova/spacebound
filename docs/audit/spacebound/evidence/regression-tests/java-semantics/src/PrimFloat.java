// Floating point: conversions with NaN/Inf/out-of-range saturation, rounding helpers,
// fmod, NaN comparisons (fcmpl/fcmpg), signed zero, Float/Double.toString shortest
// representation, parsing, and strict IEEE results. Values pass through volatile
// fields so they are not folded; a few use plain locals for the folding path.
public class PrimFloat {
    static volatile double VD;
    static volatile float VF;
    static volatile int VI;
    static volatile long VL;
    static double rd(double x) { VD = x; return VD; }
    static float rf(float x) { VF = x; return VF; }
    static int ri(int x) { VI = x; return VI; }
    static long rl(long x) { VL = x; return VL; }
    static void p(String k, Object v) { System.out.println(k + " = " + v); }

    public static void main(String[] args) {
        double[] ds = {Double.NaN, Double.POSITIVE_INFINITY, Double.NEGATIVE_INFINITY, 0.0, -0.0, 0.5, -0.5,
                1.5, -1.5, 2.5, -2.5, 0.49999999999999994, -0.49999999999999994, 2147483647.5, 2147483648.0,
                -2147483649.0, 1e10, -1e10, 9.223372036854775807E18, 9.3e18, -9.3e18, 1e300, Double.MIN_VALUE,
                -Double.MIN_VALUE, 4503599627370497.0, 65535.9, -32768.7, 300.7, -129.9};
        for (int i = 0; i < ds.length; i++) {
            double r = rd(ds[i]);
            p("d" + i + " " + ds[i] + " conv", (int) r + " " + (long) r + " " + (float) r + " " + (byte) r + " " + (short) r + " " + (int) (char) r);
            p("d" + i + " round", Math.round(r) + " " + Math.floor(r) + " " + Math.ceil(r) + " " + Math.rint(r) + " " + Math.round((float) r));
        }
        float[] fs = {Float.NaN, Float.POSITIVE_INFINITY, Float.NEGATIVE_INFINITY, 3e9f, -3e9f, 1e20f, -1e20f,
                16777217f, 0.5f, -0.5f, 2.5f, Float.MIN_VALUE, Float.MAX_VALUE, 8388608.5f, 0.49999997f};
        for (int i = 0; i < fs.length; i++) {
            float r = rf(fs[i]);
            p("f" + i + " " + fs[i] + " conv", (int) r + " " + (long) r + " " + (double) r + " " + (char) r + "|" + (byte) r + " " + Math.round(r));
        }
        double nan = Double.NaN;
        p("local d2i NaN", (int) nan + " " + (long) nan + " " + (char) nan + "|" + (short) nan);
        double inf = 1e300 * 1e10;
        p("local d2i inf", (int) inf + " " + (long) -inf + " " + (int) -inf);
        float fbig = 3e9f;
        p("local f2i 3e9", (int) fbig + " " + (long) (fbig * fbig * fbig * fbig * fbig));
        double big = 1e19;
        p("local d2l 1e19", (long) big + " " + (int) -big);

        double[][] mods = {{5.5, 2}, {-5.5, 2}, {5.5, -2}, {1, 0}, {0, 1}, {-0.0, 1}, {Double.POSITIVE_INFINITY, 2},
                {2, Double.POSITIVE_INFINITY}, {1e300, 3}, {-1, Double.NEGATIVE_INFINITY}, {Double.NaN, 1}, {3, Double.NaN},
                {0.3, 0.1}, {-7, 7}, {1e-300, 1e300}, {Double.MAX_VALUE, Double.MIN_VALUE}};
        for (int i = 0; i < mods.length; i++) {
            double a = rd(mods[i][0]), b = rd(mods[i][1]);
            p("mod" + i + " " + a + " % " + b, (a % b) + " " + (rf((float) a) % rf((float) b)) + " " + Math.IEEEremainder(a, b));
        }
        double localA = 5.5, localB = -2;
        p("local mod", localA % localB);

        double n = rd(Double.NaN);
        float nf = rf(Float.NaN);
        double one = rd(1);
        p("NaN cmp d", (n < one) + " " + (n > one) + " " + (n <= one) + " " + (n >= one) + " " + (n == n) + " " + (n != n) + " " + !(n < one) + " " + !(n > one));
        p("NaN cmp f", (nf < 1) + " " + (nf > 1) + " " + (nf == nf) + " " + (nf != nf) + " " + !(nf >= 1) + " " + !(nf <= 1));
        int branch = 0;
        if (n < one) branch |= 1;
        if (!(n >= one)) branch |= 2;
        if (n > one) branch |= 4;
        if (!(n <= one)) branch |= 8;
        if (n != n) branch |= 16;
        p("NaN branches", branch);
        p("compare", Double.compare(n, 1) + " " + Double.compare(0.0, -0.0) + " " + Float.compare(nf, Float.POSITIVE_INFINITY) + " " + Double.compare(rd(-0.0), rd(0.0)));
        p("equals", Double.valueOf(n).equals(Double.NaN) + " " + Double.valueOf(-0.0).equals(0.0) + " " + Float.valueOf(-0.0f).equals(0.0f));
        p("0.0 == -0.0", rd(0.0) == rd(-0.0));
        p("min/max zero", Math.min(rd(0.0), rd(-0.0)) + " " + Math.max(rd(-0.0), rd(0.0)) + " " + Math.min(rf(-0.0f), rf(0.0f)) + " " + Math.max(rf(-0.0f), rf(0.0f)));
        p("min/max NaN", Math.min(rd(1), n) + " " + Math.max(rf(1), nf) + " " + Math.max(n, rd(Double.POSITIVE_INFINITY)));
        p("1/-0.0", (1 / rd(-0.0)) + " " + (1 / rd(0.0)) + " " + rd(-0.0) + " " + (rd(0) * -1) + " " + (-rd(0.0)) + " " + (0.0 - rd(0.0)) + " " + (rd(-0.0) + rd(0.0)));
        p("abs -0.0", Math.abs(rd(-0.0)) + " " + Math.signum(rd(-0.0)) + " " + Math.copySign(rd(3), rd(-0.0)) + " " + Math.abs(rf(-0.0f)));
        p("special", Math.sqrt(rd(-1)) + " " + Math.sqrt(rd(-0.0)) + " " + (rd(0) / rd(0)) + " " + (rd(inf) - rd(inf)) + " " + (rd(inf) * 0) + " " + Math.sqrt(rd(2)));
        p("hashCode", Double.hashCode(-0.0) + " " + Double.hashCode(0.0) + " " + Float.hashCode(rf(1.5f)) + " " + Double.valueOf(rd(1.1)).hashCode());
        p("bits", Double.doubleToLongBits(n) + " " + Float.floatToIntBits(rf(-0.0f)) + " " + Double.doubleToRawLongBits(rd(-1.5)) + " " + Float.floatToIntBits(nf));
        p("isNaN", Double.isNaN(n) + " " + Double.isInfinite(inf) + " " + Double.isFinite(rd(1e308)) + " " + Float.isNaN(Float.intBitsToFloat(ri(0x7fc00001))));

        double[] pd = {1.0 / 3, 2.0 / 3, 0.1, 0.1 + 0.2, 100.0, 1e7, 1e-3, 1e-4, 9999999.0, 10000000.0, 1.0E21, 1e22, 1e23, 2e23,
                8.41e21, 5e-324, Double.MIN_VALUE, Double.MAX_VALUE, Double.MIN_NORMAL, 123456789012345680.0, 0.001, 1234.5678,
                -0.0, 4.35, 2.0E-3, 1.0E-5, 9.007199254740993E15, 2.2250738585072014E-308, 1.0E-322, 3.0E-44, Math.PI,
                Math.E, (double) (float) 0.1, 1e16, 1.23e-7, 12345678.9, 1.0, -1.0, 0.0, 1e15, 123456789.0, 1.0E-300,
                5.0E-324 * 3, 2.718281828459045E10, 0.30000000000000004, 1.1, 3.3, 1e100, 9.999999999999999E22};
        for (int i = 0; i < pd.length; i++) p("D" + i, Double.toString(rd(pd[i])) + " " + String.valueOf(pd[i]));
        float[] pf = {1.0f / 3, 0.1f, 1e-5f, 100.0f, 1e7f, 1e-3f, 1.0E10f, 9999999.0f, 1.0E-45f, Float.MIN_VALUE,
                Float.MAX_VALUE, Float.MIN_NORMAL, 16777216f, 0.3f, 2e-8f, 1.0e-10f, 33554432f, 8.5e9f, 1.1f * 1.1f,
                -0.0f, 1.0f, 3.4e38f, 2.0E-7f, 1.234567e-20f, 7.0E-45f, 0.001f, 123456.79f};
        for (int i = 0; i < pf.length; i++) p("F" + i, Float.toString(rf(pf[i])) + " " + String.valueOf(pf[i]));
        p("float concat", "" + rf(1.0f / 3) + "|" + rd(1.0 / 3) + "|" + rf(1e10f) + "|" + rd(-0.0));
        p("sb append", new StringBuilder().append(rf(0.1f)).append(' ').append(rd(1e-5)).append(' ').append(rf(Float.NaN)).append(' ').append(rd(Double.NEGATIVE_INFINITY)));
        p("hex", Double.toHexString(rd(1.0)) + " " + Double.toHexString(rd(-0.1)) + " " + Float.toHexString(rf(Float.MIN_VALUE)) + " " + Double.toHexString(rd(Double.MIN_VALUE)) + " " + Double.toHexString(rd(-0.0)));

        String[] ps = {"1e400", "-1e400", "NaN", "-0", "0x1p-1074", "1e-400", "  3.5  ", "Infinity", "-Infinity", "1_0",
                "1.0f", "1d", ".5", "5.", "0x1.8p1", "4.9e-324", "2.4703282292062328e-324", "2.4703282292062327e-324",
                "1.7976931348623158e308", "1.7976931348623159e308", "+.1e+2", "abc", "", "1e", "0x1p", "\t7\n", "١"};
        for (String s : ps) {
            try { p("parseD [" + s + "]", Double.parseDouble(s)); } catch (NumberFormatException e) { p("NFE [" + s + "]", e.getMessage()); }
        }
        try { Double.parseDouble(null); } catch (NullPointerException e) { p("parseD null", "NPE"); }
        p("parseF", Float.parseFloat("1.17549435E-38") + " " + Float.parseFloat("3.4028236e38") + " " + Float.parseFloat("3.4028235677973366e38") + " " + Float.parseFloat("1.4e-45") + " " + Float.parseFloat("7e-46"));
        p("valueOf", Double.valueOf("12.5") + " " + Float.valueOf("-0.0"));

        double a = rd(1e308), b2 = rd(10);
        p("overflow intermediate", a * b2 / b2);
        double tiny = rd(Double.MIN_VALUE);
        p("underflow", (tiny / 2 * 2) + " " + (tiny * 0.5) + " " + (rd(Double.MIN_NORMAL) / 3 * 3));
        p("double ops", (rd(0.1) * rd(3)) + " " + (rd(1) / rd(3)) + " " + (rd(0.1) + rd(0.7)) + " " + (rd(1e16) + rd(1) - rd(1e16)));
        p("float ops", (rf(0.1f) * rf(3f)) + " " + (rf(1f) / rf(3f)) + " " + (rf(0.1f) + rf(0.7f)) + " " + (rf(1e8f) + rf(1f) - rf(1e8f)));
        float fa = rf(16777216f);
        p("float+1", (fa + 1f) + " " + (double) (fa + 1f) + " " + (fa + 1.0));
        p("float mixed", (rf(0.1f) + rd(0.2)) + " " + (rf(0.1f) * 1.0) + " " + (float) (rd(0.1) + rd(0.2)));
        p("int to float", (float) ri(16777217) + " " + (float) ri(Integer.MAX_VALUE) + " " + (double) ri(Integer.MIN_VALUE));
        p("long to double", (double) rl(9007199254740993L) + " " + (float) rl(Long.MAX_VALUE) + " " + (double) rl(Long.MIN_VALUE) + " " + (float) rl(-1));
        p("double rounding to float", (float) rd(1.0000000596046448) + " " + (float) rd(1.00000005960464477539) + " " + (float) rd(3.4028235677973366e38) + " " + (float) rd(1e-46));
        p("float to int rounding", (int) rf(-2.9f) + " " + (int) rf(2.9f) + " " + (long) rd(-0.9999));
        p("double neg", -rd(Double.NaN) + " " + Double.doubleToRawLongBits(-rd(0.0)));
        p("Math.round edge", Math.round(rd(0.49999999999999994)) + " " + Math.round(rd(-0.5)) + " " + Math.round(rf(-2.5f)) + " " + Math.round(rd(4503599627370497.0)) + " " + Math.round(rd(9.3e18)) + " " + Math.round(rf(Float.NaN)));
        p("Math.floor/ceil -0", Math.floor(rd(-0.5)) + " " + Math.ceil(rd(-0.5)) + " " + Math.rint(rd(-0.5)) + " " + Math.rint(rd(2.5)) + " " + Math.rint(rd(3.5)));
        p("floorDiv d", Math.floor(rd(-7) / rd(2)) + " " + StrictMath.floor(rd(-0.0)));
    }
}
