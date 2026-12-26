package java.lang;

import java.util.Objects;
import java.util.Spliterator;
import java.util.stream.IntStream;
import java.util.stream.StreamSupport;

/** Methods of <code>CharSequence</code> that the runtime does not have. See the README of these sources. */
final class CharSequenceMethods {
    static IntStream chars(CharSequence text) {
        return StreamSupport.intStream(
                () -> StringMethods.chars(text.toString()).spliterator(),
                Spliterator.ORDERED | Spliterator.SIZED | Spliterator.SUBSIZED, false);
    }

    static IntStream codePoints(CharSequence text) {
        return StreamSupport.intStream(
                () -> StringMethods.codePoints(text.toString()).spliterator(), Spliterator.ORDERED, false);
    }

    static boolean isEmpty(CharSequence text) {
        return text.length() == 0;
    }

    static int compare(CharSequence a, CharSequence b) {
        if (Objects.requireNonNull(a) == Objects.requireNonNull(b)) {
            return 0;
        }
        for (int i = 0, end = Math.min(a.length(), b.length()); i < end; i++) {
            char x = a.charAt(i);
            char y = b.charAt(i);
            if (x != y) {
                return x - y;
            }
        }
        return a.length() - b.length();
    }
}
