package java.lang;

import java.lang.invoke.MethodHandles;
import java.util.Optional;

/** Methods of <code>Double</code> that the runtime does not have. See the README of these sources. */
final class DoubleMethods {
    static Optional<Double> describeConstable(Double value) {
        return Optional.of(value);
    }

    static Double resolveConstantDesc(Double value, MethodHandles.Lookup lookup) {
        return value;
    }

    static byte byteValue(Double value) {
        return (byte) value.doubleValue();
    }

    static short shortValue(Double value) {
        return (short) value.doubleValue();
    }

    static int intValue(Double value) {
        return (int) value.doubleValue();
    }

    static long longValue(Double value) {
        return (long) value.doubleValue();
    }

    static float floatValue(Double value) {
        return (float) value.doubleValue();
    }

    static boolean isNaN(Double value) {
        return Double.isNaN(value.doubleValue());
    }

    static boolean isInfinite(Double value) {
        return Double.isInfinite(value.doubleValue());
    }

    static int compareTo(Double value, Double other) {
        return Double.compare(value, other);
    }

    static double max(double a, double b) {
        return Math.max(a, b);
    }

    static double min(double a, double b) {
        return Math.min(a, b);
    }

    static double sum(double a, double b) {
        return a + b;
    }

    static int hashCode(double value) {
        return Long.hashCode(Double.doubleToLongBits(value));
    }
}
