package java.lang;

import java.lang.invoke.MethodHandles;
import java.util.Optional;

/** Methods of <code>Long</code> that the runtime does not have. See the README of these sources. */
final class LongMethods {
    static Optional<Long> describeConstable(Long value) {
        return Optional.of(value);
    }

    static Long resolveConstantDesc(Long value, MethodHandles.Lookup lookup) {
        return value;
    }

    static byte byteValue(Long value) {
        return (byte) value.longValue();
    }

    static short shortValue(Long value) {
        return (short) value.longValue();
    }

    static int intValue(Long value) {
        return (int) value.longValue();
    }

    static float floatValue(Long value) {
        return (float) value.longValue();
    }

    static double doubleValue(Long value) {
        return (double) value.longValue();
    }

    static String toString(Long value) {
        return Long.toString(value.longValue());
    }

    static int compareTo(Long value, Long other) {
        return Long.compare(value, other);
    }

    static long compress(long value, long mask) {
        long result = 0;
        for (int from = 0, to = 0; from < 64; from++) {
            if ((mask >>> from & 1) != 0) {
                result |= (value >>> from & 1) << to++;
            }
        }
        return result;
    }

    static long expand(long value, long mask) {
        long result = 0;
        for (int from = 0, to = 0; to < 64; to++) {
            if ((mask >>> to & 1) != 0) {
                result |= (value >>> from++ & 1) << to;
            }
        }
        return result;
    }

    static long parseUnsignedLong(CharSequence text, int begin, int end, int radix) {
        java.util.Objects.checkFromToIndex(begin, end, text.length());
        return Long.parseUnsignedLong(text.subSequence(begin, end).toString(), radix);
    }

    static String property(String name) {
        return name == null || name.isEmpty() ? null : System.getProperty(name);
    }

    static Long getLong(String name) {
        return getLong(name, null);
    }

    static Long getLong(String name, long other) {
        Long value = getLong(name, null);
        return value == null ? Long.valueOf(other) : value;
    }

    static Long getLong(String name, Long other) {
        String text = property(name);
        if (text != null) {
            try {
                return Long.decode(text);
            } catch (NumberFormatException e) {
                // As if it was not set.
            }
        }
        return other;
    }
}
