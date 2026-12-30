// Every java.lang.Math operation on special values (signed zeros, infinities, NaN,
// subnormals, extremes), for double, float, int and long. Math functions whose
// value may differ by 1 ulp are only printed at exact special inputs.
public class MathSpecials {
    static volatile double[] D = {0.0, -0.0, 1.0, -1.0, 0.5, -0.5, 1.5, -1.5, 2.5, -2.5, Double.NaN, Double.POSITIVE_INFINITY,
            Double.NEGATIVE_INFINITY, Double.MIN_VALUE, -Double.MIN_VALUE, Double.MAX_VALUE, -Double.MAX_VALUE, Double.MIN_NORMAL,
            4503599627370497.0, -4503599627370497.0, 0.49999999999999994, 9.223372036854776E18, -9.223372036854776E18};
    static volatile float[] F = {0.0f, -0.0f, 1.0f, -1.0f, 0.5f, -0.5f, 1.5f, -2.5f, Float.NaN, Float.POSITIVE_INFINITY,
            Float.NEGATIVE_INFINITY, Float.MIN_VALUE, -Float.MIN_VALUE, Float.MAX_VALUE, 8388609.0f, 0.49999997f, 2.14748365E9f, -2.14748365E9f};
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static String bits(double d) { return Double.isNaN(d) ? "NaN" : Double.toString(d); }

    public static void main(String[] args) {
        for (double a : D) {
            p("d1 " + a, bits(Math.sqrt(a)) + " " + bits(Math.floor(a)) + " " + bits(Math.ceil(a)) + " " + bits(Math.rint(a)) + " "
                    + Math.round(a) + " " + bits(Math.abs(a)) + " " + bits(Math.signum(a)) + " " + bits(Math.ulp(a)) + " "
                    + bits(Math.nextUp(a)) + " " + bits(Math.nextDown(a)) + " " + Math.getExponent(a) + " " + (-(int) a));
        }
        for (double a : D) {
            StringBuilder sb = new StringBuilder();
            for (double b : D) {
                sb.append(bits(Math.min(a, b))).append(',').append(bits(Math.max(a, b))).append(',')
                        .append(bits(Math.copySign(a, b))).append(',').append(exactPow(a, b) ? bits(Math.pow(a, b)) : "-").append(',')
                        .append(bits(Math.atan2(a, b))).append(',').append(bits(Math.hypot(a, b))).append(',')
                        .append(bits(Math.IEEEremainder(a, b))).append(',').append(bits(Math.nextAfter(a, b))).append(';');
            }
            p("d2 " + a, sb.toString());
        }
        for (double a : new double[]{D[0], D[1], D[10], D[11], D[12]}) {
            p("fn " + a, bits(Math.sin(a)) + " " + bits(Math.cos(a)) + " " + bits(Math.tan(a)) + " " + bits(Math.asin(a)) + " "
                    + bits(Math.acos(a)) + " " + bits(Math.atan(a)) + " " + bits(Math.exp(a)) + " " + bits(Math.log(a)) + " "
                    + bits(Math.log10(a)) + " " + bits(Math.cbrt(a)) + " " + bits(Math.sinh(a)) + " " + bits(Math.cosh(a)) + " "
                    + bits(Math.tanh(a)) + " " + bits(Math.expm1(a)) + " " + bits(Math.log1p(a)) + " " + bits(Math.toRadians(a)) + " "
                    + bits(Math.toDegrees(a)));
        }
        for (float a : F) {
            StringBuilder sb = new StringBuilder();
            sb.append(Math.round(a)).append(' ').append(Math.abs(a)).append(' ').append(Math.signum(a)).append(' ')
                    .append(Math.ulp(a)).append(' ').append(Math.nextUp(a)).append(' ').append(Math.nextDown(a)).append(' ')
                    .append(Math.getExponent(a)).append(' ').append((int) a).append(' ').append((long) a);
            for (float b : F) {
                sb.append(' ').append(Math.min(a, b)).append(',').append(Math.max(a, b)).append(',').append(Math.copySign(a, b)).append(',').append(a % b);
            }
            p("f " + a, sb.toString());
        }
        int[] is = {0, 1, -1, 2, -2, 7, -7, Integer.MAX_VALUE, Integer.MIN_VALUE};
        long[] ls = {0, 1, -1, 7, -7, Long.MAX_VALUE, Long.MIN_VALUE, Integer.MAX_VALUE, Integer.MIN_VALUE};
        for (int a : is) {
            StringBuilder sb = new StringBuilder();
            sb.append(Math.abs(a)).append(' ').append(ex(() -> Math.absExact(a))).append(' ').append(ex(() -> Math.negateExact(a)))
                    .append(' ').append(ex(() -> Math.incrementExact(a))).append(' ').append(ex(() -> Math.decrementExact(a)));
            for (int b : is) {
                sb.append(' ').append(Math.min(a, b)).append(',').append(Math.max(a, b)).append(',').append(ex(() -> Math.addExact(a, b)))
                        .append(',').append(ex(() -> Math.subtractExact(a, b))).append(',').append(ex(() -> Math.multiplyExact(a, b)))
                        .append(',').append(ex(() -> Math.floorDiv(a, b))).append(',').append(ex(() -> Math.floorMod(a, b)))
                        .append(',').append(ex(() -> Math.ceilDiv(a, b))).append(',').append(ex(() -> Math.divideExact(a, b)))
                        .append(',').append(Math.multiplyFull(a, b)).append(',').append(ex(() -> Math.clamp(a, Math.min(b, 0), Math.max(b, 0))));
            }
            p("i " + a, sb.toString());
        }
        for (long a : ls) {
            StringBuilder sb = new StringBuilder();
            sb.append(Math.abs(a)).append(' ').append(ex(() -> Math.absExact(a))).append(' ').append(ex(() -> Math.toIntExact(a)))
                    .append(' ').append(ex(() -> Math.negateExact(a))).append(' ').append(ex(() -> Math.incrementExact(a)));
            for (long b : ls) {
                sb.append(' ').append(Math.min(a, b)).append(',').append(Math.max(a, b)).append(',').append(ex(() -> Math.addExact(a, b)))
                        .append(',').append(ex(() -> Math.subtractExact(a, b))).append(',').append(ex(() -> Math.multiplyExact(a, b)))
                        .append(',').append(ex(() -> Math.floorDiv(a, b))).append(',').append(ex(() -> Math.floorMod(a, b)))
                        .append(',').append(Math.multiplyHigh(a, b)).append(',').append(Math.unsignedMultiplyHigh(a, b));
            }
            p("l " + a, sb.toString());
        }
    }

    // Inputs for which the result of pow is exact, so that a 1 ulp difference
    // between implementations cannot show.
    static boolean exactPow(double a, double b) {
        return a == 0 || Math.abs(a) == 1 || Double.isInfinite(a) || Double.isNaN(a)
                || b == 0 || b == 1 || Double.isInfinite(b) || Double.isNaN(b);
    }

    interface Op { Object run(); }
    static String ex(Op op) {
        try { return String.valueOf(op.run()); } catch (RuntimeException e) { return e.getClass().getSimpleName() + "[" + e.getMessage() + "]"; }
    }
}
