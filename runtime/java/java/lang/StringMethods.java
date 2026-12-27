package java.lang;

import java.lang.invoke.MethodHandles;
import java.util.Comparator;
import java.util.Objects;
import java.util.Optional;
import java.util.Spliterator;
import java.util.Spliterators;
import java.util.StringJoiner;
import java.util.function.Consumer;
import java.util.stream.IntStream;
import java.util.stream.Stream;
import java.util.stream.StreamSupport;

/** Methods of <code>String</code> that the runtime does not have. See the README of these sources. */
final class StringMethods {
    static final Comparator<String> CASE_INSENSITIVE_ORDER = new CaseInsensitiveComparator();

    static String join(CharSequence delimiter, Iterable<? extends CharSequence> elements) {
        Objects.requireNonNull(elements);
        StringJoiner text = new StringJoiner(delimiter);
        for (CharSequence element : elements) {
            text.add(element);
        }
        return text.toString();
    }

    static IntStream chars(String text) {
        char[] units = text.toCharArray();
        return IntStream.range(0, units.length).map(i -> units[i]);
    }

    static IntStream codePoints(String text) {
        char[] units = text.toCharArray();
        int[] points = new int[units.length];
        int count = 0;
        for (int i = 0; i < units.length; count++) {
            points[count] = Character.codePointAt(units, i);
            i += Character.charCount(points[count]);
        }
        return StreamSupport.intStream(
                Spliterators.spliterator(points, 0, count, Spliterator.ORDERED | Spliterator.IMMUTABLE), false);
    }

    static Optional<String> describeConstable(String text) {
        return Optional.of(text);
    }

    static String resolveConstantDesc(String text, MethodHandles.Lookup lookup) {
        Objects.requireNonNull(lookup);
        return text;
    }

    static int compareTo(String text, Object other) {
        return text.compareTo((String) other);
    }

    static Stream<String> lines(String text) {
        return StreamSupport.stream(new Lines(text.toCharArray()), false);
    }

    @Deprecated
    static void getBytes(String text, int begin, int end, byte[] bytes, int at) {
        Objects.requireNonNull(bytes);
        if (begin < 0 || begin > end || end > text.length()) {
            throw new StringIndexOutOfBoundsException(
                    "Range [" + begin + ", " + end + ") out of bounds for length " + text.length());
        }
        if (at < 0 || at > bytes.length - (end - begin)) {
            throw new StringIndexOutOfBoundsException(
                    "Range [" + at + ", " + at + " + " + (end - begin) + ") out of bounds for length " + bytes.length);
        }
        for (int i = begin; i < end; i++) {
            bytes[at++] = (byte) text.charAt(i);
        }
    }

    private static final class CaseInsensitiveComparator implements Comparator<String>, java.io.Serializable {
        @java.io.Serial
        private static final long serialVersionUID = 8575799808933029326L;

        @Override
        public int compare(String first, String second) {
            return first.compareToIgnoreCase(second);
        }
    }

    private static final class Lines extends Spliterators.AbstractSpliterator<String> {
        private final char[] units;
        private int next;

        Lines(char[] units) {
            super(units.length, ORDERED | IMMUTABLE | NONNULL);
            this.units = units;
        }

        @Override
        public boolean tryAdvance(Consumer<? super String> action) {
            int begin = next;
            if (begin == units.length) {
                return false;
            }
            int end = begin;
            while (end < units.length && units[end] != '\n' && units[end] != '\r') {
                end++;
            }
            next = Math.min(end + 1, units.length);
            if (next < units.length && units[end] == '\r' && units[next] == '\n') {
                next++;
            }
            action.accept(new String(units, begin, end - begin));
            return true;
        }
    }
}
