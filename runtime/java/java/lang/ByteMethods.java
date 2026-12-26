package java.lang;

/** Methods of <code>Byte</code> that the runtime does not have. See the README of these sources. */
final class ByteMethods {
    static short shortValue(Byte value) {
        return (short) value.byteValue();
    }

    static long longValue(Byte value) {
        return (long) value.byteValue();
    }

    static float floatValue(Byte value) {
        return (float) value.byteValue();
    }

    static double doubleValue(Byte value) {
        return (double) value.byteValue();
    }

    static int compareTo(Byte value, Byte other) {
        return Byte.compare(value, other);
    }

    static int compareUnsigned(byte x, byte y) {
        return Byte.toUnsignedInt(x) - Byte.toUnsignedInt(y);
    }

    static int hashCode(byte value) {
        return value;
    }

    static long toUnsignedLong(byte value) {
        return Byte.toUnsignedInt(value);
    }

    static byte parseByte(String text, int radix) {
        int value = Integer.parseInt(text, radix);
        if (value < Byte.MIN_VALUE || value > Byte.MAX_VALUE) {
            throw new NumberFormatException("Value out of range. Value:\"" + text + "\" Radix:" + radix);
        }
        return (byte) value;
    }

    static Byte valueOf(String text, int radix) {
        return parseByte(text, radix);
    }
}
