package java.lang;

import java.lang.invoke.MethodHandles;
import java.util.Optional;

/** Methods of <code>Integer</code> that the runtime does not have. See the README of these sources. */
final class IntegerMethods {
    static Optional<Integer> describeConstable(Integer value) {
        return Optional.of(value);
    }

    static Integer resolveConstantDesc(Integer value, MethodHandles.Lookup lookup) {
        return value;
    }

    static int compress(int value, int mask) {
        int result = 0;
        for (int from = 0, to = 0; from < 32; from++) {
            if ((mask >>> from & 1) != 0) {
                result |= (value >>> from & 1) << to++;
            }
        }
        return result;
    }

    static int expand(int value, int mask) {
        int result = 0;
        for (int from = 0, to = 0; to < 32; to++) {
            if ((mask >>> to & 1) != 0) {
                result |= (value >>> from++ & 1) << to;
            }
        }
        return result;
    }

    static int parseUnsignedInt(CharSequence text, int begin, int end, int radix) {
        java.util.Objects.checkFromToIndex(begin, end, text.length());
        return Integer.parseUnsignedInt(text.subSequence(begin, end).toString(), radix);
    }

    static Integer getInteger(String name, Integer other) {
        String text = LongMethods.property(name);
        if (text != null) {
            try {
                return Integer.decode(text);
            } catch (NumberFormatException e) {
                // As if it was not set.
            }
        }
        return other;
    }
}
