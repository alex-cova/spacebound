package java.lang;

/** Methods of <code>StrictMath</code> that the runtime does not have. See the README of these sources. */
final class StrictMathMethods {
    static double expm1(double x) {
        return FdLibm.Expm1.compute(x);
    }

    static double log1p(double x) {
        return FdLibm.Log1p.compute(x);
    }

    static double random() {
        return Math.random();
    }

    static float nextAfter(float start, double direction) {
        return Math.nextAfter(start, direction);
    }

    static float nextDown(float value) {
        return Math.nextDown(value);
    }

    static float nextUp(float value) {
        return Math.nextUp(value);
    }

    static float scalb(float value, int factor) {
        return Math.scalb(value, factor);
    }

    static int getExponent(float value) {
        return Math.getExponent(value);
    }

    static long ceilDivExact(long x, long y) {
        return Math.ceilDivExact(x, y);
    }

    static long floorDivExact(long x, long y) {
        return Math.floorDivExact(x, y);
    }

    static long unsignedMultiplyHigh(long x, long y) {
        return Math.unsignedMultiplyHigh(x, y);
    }
}
