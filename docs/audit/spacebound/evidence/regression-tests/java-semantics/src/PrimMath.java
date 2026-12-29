// java.lang.Math / StrictMath transcendental functions. Math.* results may differ by
// 1 ulp from StrictMath by specification; StrictMath.* must be bit-exact (fdlibm).
// Lines labelled "Math" may legally differ; lines labelled "Strict" may not.
public class PrimMath {
    static volatile double VD;
    static double rd(double x) { VD = x; return VD; }
    static void p(String k, Object v) { System.out.println(k + " = " + v); }

    public static void main(String[] args) {
        double[] xs = {0.0, -0.0, 0.5, 1.0, 2.0, 10.0, 1e-10, 1e10, 1e300, -3.7, Math.PI, Math.PI / 2, 100.25, 1e-310,
                Double.NaN, Double.POSITIVE_INFINITY, Double.NEGATIVE_INFINITY};
        for (int i = 0; i < xs.length; i++) {
            double x = rd(xs[i]);
            p("Strict" + i + " " + x, StrictMath.sin(x) + " " + StrictMath.cos(x) + " " + StrictMath.tan(x) + " "
                    + StrictMath.exp(x) + " " + StrictMath.log(x) + " " + StrictMath.log10(x) + " " + StrictMath.sqrt(x) + " "
                    + StrictMath.cbrt(x) + " " + StrictMath.atan(x) + " " + StrictMath.asin(x) + " " + StrictMath.acos(x) + " "
                    + StrictMath.sinh(x) + " " + StrictMath.cosh(x) + " " + StrictMath.tanh(x) + " " + StrictMath.expm1(x) + " "
                    + StrictMath.log1p(x) + " " + StrictMath.pow(x, 0.5) + " " + StrictMath.pow(2, x) + " " + StrictMath.atan2(x, -1.0)
                    + " " + StrictMath.hypot(x, 3));
            p("Math" + i + " " + x, Math.sin(x) + " " + Math.cos(x) + " " + Math.tan(x) + " " + Math.exp(x) + " "
                    + Math.log(x) + " " + Math.log10(x) + " " + Math.sqrt(x) + " " + Math.cbrt(x) + " " + Math.atan(x) + " "
                    + Math.pow(x, 0.5) + " " + Math.pow(2, x) + " " + Math.atan2(x, -1.0) + " " + Math.hypot(x, 3));
        }
        p("Strict pow specials", StrictMath.pow(rd(-8), rd(1.0 / 3)) + " " + StrictMath.pow(rd(-2), rd(3)) + " " + StrictMath.pow(rd(0), rd(-1)) + " " + StrictMath.pow(rd(-0.0), rd(-3)) + " " + StrictMath.pow(rd(1), rd(Double.NaN)) + " " + StrictMath.pow(rd(Double.NaN), rd(0)));
        p("Math pow specials", Math.pow(rd(-8), rd(1.0 / 3)) + " " + Math.pow(rd(-2), rd(3)) + " " + Math.pow(rd(0), rd(-1)) + " " + Math.pow(rd(-0.0), rd(-3)) + " " + Math.pow(rd(1), rd(Double.NaN)) + " " + Math.pow(rd(Double.NaN), rd(0)));
        p("Strict exact", Math.ulp(rd(1.0)) + " " + Math.nextUp(rd(1.0)) + " " + Math.nextDown(rd(0.0)) + " " + Math.nextAfter(rd(1), rd(0)) + " " + Math.scalb(rd(1), 1024) + " " + Math.scalb(rd(1), -1075) + " " + Math.getExponent(rd(0.1)) + " " + Math.getExponent(rd(0.0)) + " " + Math.fma(rd(0.1), rd(10), rd(-1)) + " " + Math.fma(0.1f, 10f, -1f));
        p("Strict deg", Math.toRadians(rd(180)) + " " + Math.toDegrees(rd(Math.PI)) + " " + StrictMath.toRadians(rd(90)));
    }
}
