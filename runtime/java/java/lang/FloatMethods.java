package java.lang;

import java.lang.invoke.MethodHandles;
import java.util.Optional;

/** Methods of <code>Float</code> that the runtime does not have. See the README of these sources. */
final class FloatMethods {
    static Optional<Float> describeConstable(Float value) {
        return Optional.of(value);
    }

    static Float resolveConstantDesc(Float value, MethodHandles.Lookup lookup) {
        return value;
    }

    static byte byteValue(Float value) {
        return (byte) value.floatValue();
    }

    static short shortValue(Float value) {
        return (short) value.floatValue();
    }

    static int intValue(Float value) {
        return (int) value.floatValue();
    }

    static long longValue(Float value) {
        return (long) value.floatValue();
    }

    static double doubleValue(Float value) {
        return (double) value.floatValue();
    }

    static boolean isNaN(Float value) {
        return Float.isNaN(value.floatValue());
    }

    static boolean isInfinite(Float value) {
        return Float.isInfinite(value.floatValue());
    }

    static int compareTo(Float value, Float other) {
        return Float.compare(value, other);
    }

    static float max(float a, float b) {
        return Math.max(a, b);
    }

    static float min(float a, float b) {
        return Math.min(a, b);
    }

    static float sum(float a, float b) {
        return a + b;
    }

    static int hashCode(float value) {
        return Float.floatToIntBits(value);
    }

    static String toHexString(float value) {
        if (Math.abs(value) < Float.MIN_NORMAL && value != 0) {
            // A subnormal float is a normal double. Its text has the exponent
            // of a float.
            String text = Double.toHexString(Math.scalb((double) value, Double.MIN_EXPONENT - Float.MIN_EXPONENT));
            return text.replaceFirst("p-1022$", "p-126");
        }
        return Double.toHexString(value);
    }

    static float float16ToFloat(short bits) {
        int exponent = bits >> 10 & 0x1F;
        int fraction = bits & 0x3FF;
        int sign = (bits & 0x8000) << 16;
        if (exponent == 0) {
            float value = fraction * 0x1p-24f;
            return sign == 0 ? value : -value;
        }
        if (exponent == 0x1F) {
            // A processor makes every NaN a quiet one.
            return Float.intBitsToFloat(sign | 0x7F800000 | (fraction == 0 ? 0 : 0x400000) | fraction << 13);
        }
        return Float.intBitsToFloat(sign | exponent + 112 << 23 | fraction << 13);
    }

    static short floatToFloat16(float value) {
        int bits = Float.floatToRawIntBits(value);
        int sign = bits >>> 16 & 0x8000;
        if (Float.isNaN(value)) {
            return (short) (sign | 0x7E00 | (bits & 0x7FE000) >> 13);
        }
        float size = Math.abs(value);
        if (size >= 65520) {
            return (short) (sign | 0x7C00);
        }
        if (size <= 0x1p-25f) {
            return (short) sign;
        }
        int exponent = Math.max(Math.getExponent(size), -14);
        // Rounds to the ten bits that a half has.
        int units = (int) Math.rint((double) size * Math.scalb(1.0, 10 - exponent));
        return (short) (sign | (exponent + 14 << 10) + units);
    }
}
