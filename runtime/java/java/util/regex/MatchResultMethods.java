package java.util.regex;

import java.util.Map;

/** Calls of <code>MatchResult</code>. The runtime's own <code>Matcher</code> is one, but has no methods that an
 * interface could find. See the README of these sources. */
final class MatchResultMethods {
    static int start(MatchResult result) {
        return result instanceof Matcher matcher ? matcher.start() : result.start();
    }

    static int start(MatchResult result, int group) {
        return result instanceof Matcher matcher ? matcher.start(group) : result.start(group);
    }

    static int start(MatchResult result, String name) {
        return result instanceof Matcher matcher ? matcher.start(name) : result.start(name);
    }

    static int end(MatchResult result) {
        return result instanceof Matcher matcher ? matcher.end() : result.end();
    }

    static int end(MatchResult result, int group) {
        return result instanceof Matcher matcher ? matcher.end(group) : result.end(group);
    }

    static int end(MatchResult result, String name) {
        return result instanceof Matcher matcher ? matcher.end(name) : result.end(name);
    }

    static String group(MatchResult result) {
        return result instanceof Matcher matcher ? matcher.group() : result.group();
    }

    static String group(MatchResult result, int group) {
        return result instanceof Matcher matcher ? matcher.group(group) : result.group(group);
    }

    static String group(MatchResult result, String name) {
        return result instanceof Matcher matcher ? matcher.group(name) : result.group(name);
    }

    static int groupCount(MatchResult result) {
        return result instanceof Matcher matcher ? matcher.groupCount() : result.groupCount();
    }

    static Map<String, Integer> namedGroups(MatchResult result) {
        return result instanceof Matcher matcher ? matcher.namedGroups() : result.namedGroups();
    }

    static boolean hasMatch(MatchResult result) {
        return result instanceof Matcher matcher ? matcher.hasMatch() : result.hasMatch();
    }
}
