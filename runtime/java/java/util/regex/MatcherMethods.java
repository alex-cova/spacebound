package java.util.regex;

import java.util.ConcurrentModificationException;
import java.util.Map;
import java.util.Objects;
import java.util.Spliterator;
import java.util.Spliterators;
import java.util.function.Consumer;
import java.util.function.Function;
import java.util.stream.Stream;
import java.util.stream.StreamSupport;

/** Methods of <code>Matcher</code> that the runtime does not have. See the README of these sources. */
final class MatcherMethods {
    static boolean hasMatch(Matcher matcher) {
        try {
            matcher.start();
            return true;
        } catch (IllegalStateException e) {
            return false;
        }
    }

    static Map<String, Integer> namedGroups(Matcher matcher) {
        return matcher.pattern().namedGroups();
    }

    static MatchResult toMatchResult(Matcher matcher) {
        return new Matcher$ImmutableMatchResult(matcher);
    }

    static Stream<MatchResult> results(Matcher matcher) {
        matcher.reset();
        return StreamSupport.stream(
                new Spliterators.AbstractSpliterator<MatchResult>(
                        Long.MAX_VALUE, Spliterator.ORDERED | Spliterator.NONNULL) {
                    @Override
                    public boolean tryAdvance(Consumer<? super MatchResult> action) {
                        if (!matcher.find()) {
                            return false;
                        }
                        action.accept(matcher.toMatchResult());
                        return true;
                    }
                }, false);
    }

    static String replaceAll(Matcher matcher, Function<MatchResult, String> replacer) {
        return replace(matcher, replacer, false);
    }

    static String replaceFirst(Matcher matcher, Function<MatchResult, String> replacer) {
        return replace(matcher, replacer, true);
    }

    private static String replace(Matcher matcher, Function<MatchResult, String> replacer, boolean isFirstOnly) {
        Objects.requireNonNull(replacer);
        matcher.reset();
        StringBuilder text = new StringBuilder();
        while (matcher.find()) {
            int start = matcher.start();
            int end = matcher.end();
            String replacement = replacer.apply(matcher);
            if (!matcher.hasMatch() || matcher.start() != start || matcher.end() != end) {
                throw new ConcurrentModificationException();
            }
            matcher.appendReplacement(text, replacement);
            if (isFirstOnly) {
                break;
            }
        }
        matcher.appendTail(text);
        return text.toString();
    }
}
