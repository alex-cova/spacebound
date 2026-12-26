package java.util.regex;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Spliterator;
import java.util.function.Predicate;
import java.util.stream.Stream;
import java.util.stream.StreamSupport;

/** Methods of <code>Pattern</code> that the runtime does not have. See the README of these sources. */
final class PatternMethods {
    static Predicate<String> asPredicate(Pattern pattern) {
        return text -> pattern.matcher(text).find();
    }

    static Predicate<String> asMatchPredicate(Pattern pattern) {
        return text -> pattern.matcher(text).matches();
    }

    static Stream<String> splitAsStream(Pattern pattern, CharSequence text) {
        return StreamSupport.stream(
                () -> Arrays.asList(split(pattern, text)).spliterator(), Spliterator.ORDERED | Spliterator.NONNULL, false);
    }

    // Unlike a split, the stream of an empty text is a stream of that text.
    private static String[] split(Pattern pattern, CharSequence text) {
        return text.length() == 0 ? new String[] {""} : pattern.split(text);
    }

    static String[] splitWithDelimiters(Pattern pattern, CharSequence text, int limit) {
        List<String> parts = new ArrayList<>();
        Matcher matcher = pattern.matcher(text);
        String whole = text.toString();
        int from = 0;
        int matches = 0;
        while (matcher.find() && (limit <= 0 || matches < limit - 1)) {
            if (from == 0 && matcher.end() == 0) {
                // No empty text before a match of nothing at the start.
                continue;
            }
            parts.add(whole.substring(from, matcher.start()));
            parts.add(matcher.group());
            from = matcher.end();
            matches++;
        }
        if (from == 0) {
            return new String[] {whole};
        }
        parts.add(whole.substring(from));
        int size = parts.size();
        while (limit == 0 && size > 0 && parts.get(size - 1).isEmpty()) {
            size--;
        }
        return parts.subList(0, size).toArray(new String[size]);
    }

    static Map<String, Integer> namedGroups(Pattern pattern) {
        String[] names = groupNames(pattern);
        Map<String, Integer> groups = new HashMap<>();
        for (int i = 0; i < names.length; i++) {
            if (names[i] != null) {
                groups.put(names[i], i);
            }
        }
        return Map.copyOf(groups);
    }

    /** The name of each group, or null. */
    private static native String[] groupNames(Pattern pattern);
}
