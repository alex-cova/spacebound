package java.lang;

import java.lang.constant.ConstantDescs;
import java.lang.constant.DynamicConstantDesc;
import java.util.Optional;

/** Methods of <code>Short</code> that the runtime does not have. See the README of these sources. */
final class ShortMethods {
    static Optional<DynamicConstantDesc<Short>> describeConstable(Short value) {
        return Optional.of(DynamicConstantDesc.ofNamed(ConstantDescs.BSM_EXPLICIT_CAST, "_",
                ConstantDescs.CD_short, Integer.valueOf((int) value.shortValue())));
    }

    static byte byteValue(Short value) {
        return (byte) value.shortValue();
    }

    static long longValue(Short value) {
        return (long) value.shortValue();
    }

    static float floatValue(Short value) {
        return (float) value.shortValue();
    }

    static double doubleValue(Short value) {
        return (double) value.shortValue();
    }

    static int compareTo(Short value, Short other) {
        return Short.compare(value, other);
    }

    static int compareUnsigned(short x, short y) {
        return Short.toUnsignedInt(x) - Short.toUnsignedInt(y);
    }

    static int hashCode(short value) {
        return value;
    }

    static long toUnsignedLong(short value) {
        return Short.toUnsignedInt(value);
    }

    static short parseShort(String text, int radix) {
        int value = Integer.parseInt(text, radix);
        if (value < Short.MIN_VALUE || value > Short.MAX_VALUE) {
            throw new NumberFormatException("Value out of range. Value:\"" + text + "\" Radix:" + radix);
        }
        return (short) value;
    }

    static Short valueOf(String text, int radix) {
        return parseShort(text, radix);
    }

    static short reverseBytes(short value) {
        return (short) ((value & 0xFF) << 8 | (value >> 8) & 0xFF);
    }
}
