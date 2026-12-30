// Java's Math.pow returns NaN where C's pow() returns 1.0: base 1.0 with a NaN
// exponent, and base 1.0 or -1.0 with an infinite exponent (Math.pow javadoc).
// StrictMath.pow is shown for comparison.
public class MathPowSpecials {
    static volatile double one = 1.0, nan = Double.NaN, inf = Double.POSITIVE_INFINITY;

    public static void main(String[] args) {
        System.out.println("pow(1, NaN) = " + Math.pow(one, nan));
        System.out.println("pow(1, +Inf) = " + Math.pow(one, inf));
        System.out.println("pow(1, -Inf) = " + Math.pow(one, -inf));
        System.out.println("pow(-1, +Inf) = " + Math.pow(-one, inf));
        System.out.println("pow(-1, -Inf) = " + Math.pow(-one, -inf));
        System.out.println("constant pow(1, NaN) = " + Math.pow(1.0, Double.NaN));
        System.out.println("StrictMath = " + StrictMath.pow(one, nan) + " " + StrictMath.pow(one, inf) + " " + StrictMath.pow(-one, -inf));
    }
}
