package java.lang;

import java.lang.invoke.MethodHandles;
import java.util.Comparator;
import java.util.Objects;
import java.util.Optional;
import java.util.Spliterator;
import java.util.Spliterators;
import java.util.StringJoiner;
import java.util.function.Consumer;
import java.util.regex.Pattern;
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

    static boolean matches(String text, String regex) {
        return Pattern.matches(regex, text);
    }

    static String replaceAll(String text, String regex, String replacement) {
        return Pattern.compile(regex).matcher(text).replaceAll(replacement);
    }

    static String replaceFirst(String text, String regex, String replacement) {
        return Pattern.compile(regex).matcher(text).replaceFirst(replacement);
    }

    static String[] split(String text, String regex) {
        return split(text, regex, 0);
    }

    static String[] split(String text, String regex, int limit) {
        int unit = onlyUnit(regex);
        return unit < 0 ? Pattern.compile(regex).split(text, limit) : split(text, (char) unit, limit, false);
    }

    static String[] splitWithDelimiters(String text, String regex, int limit) {
        int unit = onlyUnit(regex);
        return unit < 0
                ? Pattern.compile(regex).splitWithDelimiters(text, limit)
                : split(text, (char) unit, limit, true);
    }

    /** The one unit that a simple expression matches, or -1. It needs no <code>Pattern</code>. */
    private static int onlyUnit(String regex) {
        if (regex == null) {
            throw new NullPointerException("Cannot invoke \"String.length()\" because \"regex\" is null");
        }
        int length = regex.length();
        if (length == 0 || length > 2) {
            return -1;
        }
        char unit = regex.charAt(length - 1);
        if (Character.isSurrogate(unit)) {
            return -1;
        }
        if (length == 1) {
            return ".$|()[{^?*+\\".indexOf(unit) < 0 ? unit : -1;
        }
        boolean named = unit >= '0' && unit <= '9' || unit >= 'a' && unit <= 'z' || unit >= 'A' && unit <= 'Z';
        return regex.charAt(0) == '\\' && !named ? unit : -1;
    }

    private static String[] split(String text, char unit, int limit, boolean withDelimiters) {
        int found = 0;
        for (int at = text.indexOf(unit); at >= 0 && (limit <= 0 || found + 1 < limit); at = text.indexOf(unit, at + 1)) {
            found++;
        }
        if (found == 0) {
            return new String[] {text};
        }
        String[] parts = new String[(withDelimiters ? 2 * found : found) + 1];
        String delimiter = withDelimiters ? String.valueOf(unit) : null;
        int count = 0;
        int start = 0;
        for (int i = 0; i < found; i++) {
            int end = text.indexOf(unit, start);
            parts[count++] = text.substring(start, end);
            if (withDelimiters) {
                parts[count++] = delimiter;
            }
            start = end + 1;
        }
        parts[count++] = text.substring(start);
        if (limit != 0) {
            return parts;
        }
        while (count > 0 && parts[count - 1].isEmpty()) {
            count--;
        }
        if (count == parts.length) {
            return parts;
        }
        String[] shorter = new String[count];
        System.arraycopy(parts, 0, shorter, 0, count);
        return shorter;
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
