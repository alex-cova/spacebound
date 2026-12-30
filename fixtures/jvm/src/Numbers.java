/** Every arithmetic, logical and conversion instruction over the values where they go wrong. */
public class Numbers {
    static final int[] INTS = {0, 1, -1, 2, -2, 3, 7, 10, 31, 32, 33, 63, 64, 127, 128, 255, 256, -128, -129,
        32767, 32768, -32768, -32769, 65535, 65536, 0x55555555, 0xAAAAAAAA, 1 << 24, (1 << 24) + 1,
        Integer.MAX_VALUE, Integer.MIN_VALUE, Integer.MAX_VALUE - 1, Integer.MIN_VALUE + 1};
    static final long[] LONGS = {0, 1, -1, 2, -2, 3, 7, 10, 31, 32, 63, 64, 65, 255, 65535, 1L << 31, (1L << 31) - 1,
        -(1L << 31), -(1L << 31) - 1, 1L << 32, (1L << 53) + 1, -(1L << 53) - 1, 0x5555555555555555L,
        0xAAAAAAAAAAAAAAAAL, Long.MAX_VALUE, Long.MIN_VALUE, Long.MAX_VALUE - 1, Long.MIN_VALUE + 1, 1L << 62};
    static final float[] FLOATS = {0f, -0f, 1f, -1f, 0.5f, -0.5f, 1.5f, 2.5f, -2.5f, 0.1f, 1e10f, -1e10f, 1e20f, -1e20f,
        16777216f, 16777217f, 2147483647f, -2147483648f, 9.223372e18f, -9.223372e18f, Float.MIN_VALUE, -Float.MIN_VALUE,
        Float.MIN_NORMAL, Float.MAX_VALUE, -Float.MAX_VALUE, Float.POSITIVE_INFINITY, Float.NEGATIVE_INFINITY, Float.NaN};
    static final double[] DOUBLES = {0d, -0d, 1d, -1d, 0.5, -0.5, 1.5, 2.5, -2.5, 0.1, 1e10, -1e10, 1e300, -1e300, 4.35, 100,
        2147483647d, 2147483648d, -2147483648d, -2147483649d, 9.007199254740993e15, 9.223372036854775807e18, -9.3e18,
        Double.MIN_VALUE, -Double.MIN_VALUE, Double.MIN_NORMAL, Double.MAX_VALUE, -Double.MAX_VALUE,
        Float.MAX_VALUE * 1.0000001, 3.4028235677973366e38, 1.401298464324817e-45, 7.006492321624085e-46,
        Double.POSITIVE_INFINITY, Double.NEGATIVE_INFINITY, Double.NaN};

    static long hash;
    static int count;

    static void add(long v) {
        hash = hash * 1000003 + v;
        count++;
    }

    static void add(float v) { add(Float.floatToIntBits(v)); }
    static void add(double v) { add(Double.doubleToLongBits(v)); }

    static void done(String what) {
        System.out.println(what + " " + count + " " + Long.toHexString(hash));
        hash = 0;
        count = 0;
    }

    public static void main(String[] args) {
        ints();
        longs();
        floats();
        doubles();
        conversions();
        compound();
        constants();
        samples();
    }

    static void ints() {
        for (int a : INTS) for (int b : INTS) add(a + b);
        done("iadd");
        for (int a : INTS) for (int b : INTS) add(a - b);
        done("isub");
        for (int a : INTS) for (int b : INTS) add(a * b);
        done("imul");
        for (int a : INTS) for (int b : INTS) try { add(a / b); } catch (ArithmeticException e) { add(e.getMessage().length()); }
        done("idiv");
        for (int a : INTS) for (int b : INTS) try { add(a % b); } catch (ArithmeticException e) { add(e.getMessage().length()); }
        done("irem");
        for (int a : INTS) for (int b : INTS) { add(a << b); add(a >> b); add(a >>> b); }
        done("ishift");
        for (int a : INTS) for (int b : INTS) { add(a & b); add(a | b); add(a ^ b); }
        done("ilogic");
        for (int a : INTS) { add(-a); add(~a); }
        done("ineg");
        for (int a : INTS) for (int b : INTS)
            add((a < b ? 1 : 0) | (a <= b ? 2 : 0) | (a > b ? 4 : 0) | (a >= b ? 8 : 0) | (a == b ? 16 : 0) | (a != b ? 32 : 0));
        done("if_icmp");
        for (int a : INTS)
            add((a < 0 ? 1 : 0) | (a <= 0 ? 2 : 0) | (a > 0 ? 4 : 0) | (a >= 0 ? 8 : 0) | (a == 0 ? 16 : 0) | (a != 0 ? 32 : 0));
        done("if");
    }

    static void longs() {
        for (long a : LONGS) for (long b : LONGS) { add(a + b); add(a - b); add(a * b); }
        done("ladd lsub lmul");
        for (long a : LONGS) for (long b : LONGS) try { add(a / b); add(a % b); } catch (ArithmeticException e) { add(e.getMessage().length()); }
        done("ldiv lrem");
        for (long a : LONGS) for (int b : INTS) { add(a << b); add(a >> b); add(a >>> b); }
        done("lshift");
        // A long shift count: only its low six bits count.
        for (long a : LONGS) for (long b : LONGS) { add(a << b); add(a >> b); add(a >>> b); }
        done("lshift by long");
        for (long a : LONGS) for (long b : LONGS) { add(a & b); add(a | b); add(a ^ b); add(Long.compare(a, b)); }
        done("llogic");
        for (long a : LONGS) { add(-a); add(~a); }
        done("lneg");
        for (long a : LONGS) for (long b : LONGS)
            add((a < b ? 1 : 0) | (a <= b ? 2 : 0) | (a > b ? 4 : 0) | (a >= b ? 8 : 0) | (a == b ? 16 : 0) | (a != b ? 32 : 0));
        done("lcmp");
    }

    static void floats() {
        for (float a : FLOATS) for (float b : FLOATS) { add(a + b); add(a - b); }
        done("fadd fsub");
        for (float a : FLOATS) for (float b : FLOATS) { add(a * b); add(a / b); }
        done("fmul fdiv");
        for (float a : FLOATS) for (float b : FLOATS) add(a % b);
        // An optimizer may look at constant operands, and at a dividend that is never infinite.
        for (int i : INTS) { float f = i; double d = i; add(f % Float.NaN); add(d % Double.NaN); }
        for (float a : FLOATS) { add(a % Float.NaN); add(Float.NaN % a); add(a % 0f); add(Float.POSITIVE_INFINITY % a); add(a % Float.NEGATIVE_INFINITY); }
        done("frem");
        for (float a : FLOATS) add(-a);
        done("fneg");
        // The six comparisons need both fcmpl and fcmpg, whose answers differ for NaN.
        for (float a : FLOATS) for (float b : FLOATS)
            add((a < b ? 1 : 0) | (a <= b ? 2 : 0) | (a > b ? 4 : 0) | (a >= b ? 8 : 0) | (a == b ? 16 : 0) | (a != b ? 32 : 0));
        done("fcmp");
        for (float a : FLOATS) for (float b : FLOATS)
            add((!(a < b) ? 1 : 0) | (!(a <= b) ? 2 : 0) | (!(a > b) ? 4 : 0) | (!(a >= b) ? 8 : 0));
        done("not fcmp");
    }

    static void doubles() {
        for (double a : DOUBLES) for (double b : DOUBLES) { add(a + b); add(a - b); }
        done("dadd dsub");
        for (double a : DOUBLES) for (double b : DOUBLES) { add(a * b); add(a / b); }
        done("dmul ddiv");
        for (double a : DOUBLES) for (double b : DOUBLES) add(a % b);
        for (double a : DOUBLES) { add(a % Double.NaN); add(Double.NaN % a); add(a % 0d); add(Double.POSITIVE_INFINITY % a); add(a % Double.NEGATIVE_INFINITY); }
        done("drem");
        for (double a : DOUBLES) add(-a);
        done("dneg");
        for (double a : DOUBLES) for (double b : DOUBLES)
            add((a < b ? 1 : 0) | (a <= b ? 2 : 0) | (a > b ? 4 : 0) | (a >= b ? 8 : 0) | (a == b ? 16 : 0) | (a != b ? 32 : 0));
        done("dcmp");
        for (double a : DOUBLES) for (double b : DOUBLES)
            add((!(a < b) ? 1 : 0) | (!(a <= b) ? 2 : 0) | (!(a > b) ? 4 : 0) | (!(a >= b) ? 8 : 0));
        done("not dcmp");
        // Where C's pow differs from Java's: a NaN exponent, and 1 or -1 to an
        // infinite power. These results are exact, so no rounding can differ.
        for (double a : DOUBLES) for (double b : new double[] {Double.NaN, Double.POSITIVE_INFINITY, Double.NEGATIVE_INFINITY, 0d, -0d, 1d}) {
            add(Math.pow(a, b));
            add(StrictMath.pow(a, b));
        }
        done("pow specials");
    }

    static void conversions() {
        for (int a : INTS) { add((byte) a); add((char) a); add((short) a); add((long) a); add((float) a); add((double) a); }
        done("i2x");
        for (long a : LONGS) { add((int) a); add((float) a); add((double) a); add((byte) a); add((char) a); add((short) a); }
        done("l2x");
        for (float a : FLOATS) { add((int) a); add((long) a); add((double) a); add((byte) a); add((char) a); add((short) a); }
        done("f2x");
        for (double a : DOUBLES) { add((int) a); add((long) a); add((float) a); add((byte) a); add((char) a); add((short) a); }
        done("d2x");
    }

    static byte sb = 120;
    static short ss = 32760;
    static char sc = 65530;
    int field = 5;

    static void compound() {
        byte b = 127; b++; add(b); b += 200; add(b); b >>>= 1; add(b); b *= 3; add(b); b /= 0.3; add(b);
        short s = -32768; s--; add(s); s += 100000; add(s); s >>= 3; add(s); s ^= 0x12345; add(s);
        char c = 0; c--; add(c); c += 1.7; add(c); c -= 5; add(c); c <<= 9; add(c);
        int i = Integer.MAX_VALUE; i++; add(i); i += 1000; add(i); i -= -40000; add(i); i *= 1.5f; add(i); i <<= 33L; add(i);
        long l = 5; l <<= 70; add(l); l += 0.9; add(l); l /= -2; add(l); l %= 3; add(l);
        float f = 1; f += 1e-8; add(f); f++; add(f); f /= 0; add(f); f -= f; add(f);
        double d = 0.1; d += 0.2; add(d); d *= 3; add(d); d--; add(d); d %= 0.7; add(d);
        for (int n = 0; n < 20; n++) { sb++; ss += 3; sc += 7; add(sb); add(ss); add(sc); }
        Numbers o = new Numbers(); add(o.field++ + ++o.field); add(o.field--); add(o.field);
        int k = 3; k = k++ + ++k * k--; add(k);
        add('a' + 1); add((char) ('a' + 1)); add(1 + 2L + 3f + 4d);
        done("compound");
    }

    static void constants() {
        add(-1); add(5); add(-128); add(127); add(128); add(-32768); add(32767); add(32768); add(0x7fffffff);
        add(0L); add(1L); add(2L); add(0x123456789abcdefL); add(0f); add(1f); add(2f); add(3f); add(1.17549435e-38f);
        add(0d); add(1d); add(2d); add(Math.PI); add(4.9e-324); add(1.7976931348623157e308); add(-0d); add(0x1.fffffep127f);
        done("constants");
    }

    static void samples() {
        System.out.println((int) Float.NaN + " " + (long) Double.NaN + " " + (int) 1e20 + " " + (long) -1e30f + " " + (char) -1e9);
        System.out.println(5 % -3 + " " + -5 % 3 + " " + -5.5 % 3 + " " + 5.5f % -0f + " " + -0.0 % 1 + " " + 1e308 * 10);
        System.out.println(Integer.MIN_VALUE / -1 + " " + Integer.MIN_VALUE % -1 + " " + Long.MIN_VALUE / -1 + " " + Long.MIN_VALUE % -1);
        System.out.println((float) 0.1 + " " + (double) 0.1f + " " + (float) 1e-50 + " " + (float) 16777217 + " " + (float) Long.MAX_VALUE);
        System.out.println(1.0f / 3 + " " + 1.0 / 3 + " " + 100.0f / 3.0f + " " + 2e-45f + " " + 1.0E7 + " " + 1.0E-3 + " " + 9999999.0 + " " + 123456789f);
        System.out.println((0.1 + 0.2) + " " + (0.1f + 0.2f) + " " + 4.35 * 100 + " " + 1.1f * 1.1f + " " + 3 * 0.1);
    }
}
