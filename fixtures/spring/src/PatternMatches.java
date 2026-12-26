import java.time.Duration;
import java.time.format.DateTimeParseException;
import java.util.Arrays;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** What patterns match and which groups they report, also after giving up a part. */
public class PatternMatches {
    private static void match(String regex, String... inputs) {
        for (String input : inputs) {
            Matcher matcher = Pattern.compile(regex).matcher(input);
            StringBuilder line = new StringBuilder(regex + " on " + shown(input) + ":");
            if (matcher.matches()) {
                line.append(" all").append(groups(matcher));
            }
            matcher.reset();
            while (matcher.find()) {
                line.append(" found").append(groups(matcher));
            }
            System.out.println(line);
        }
    }

    private static String groups(Matcher matcher) {
        StringBuilder text = new StringBuilder();
        for (int group = 0; group <= matcher.groupCount(); group++) {
            text.append(' ').append(matcher.start(group)).append('-').append(matcher.end(group));
        }
        return text.toString();
    }

    private static String shown(String input) {
        return '"' + input.replace("\r", "\\r").replace("\n", "\\n") + '"';
    }

    private static String stackOverflow(String regex, String input) {
        try {
            return "" + input.matches(regex);
        } catch (StackOverflowError e) {
            return "StackOverflowError";
        }
    }

    public static void main(String[] args) {
        // Groups of parts that were tried and given up.
        match("(?:(\\d+)H)?(?:(\\d+)M)?", "1M", "2H1M");
        match("(?:([a-z]+)x|y([a-z]+))z", "yabz");
        match("(?:(a)|(b))*", "abab");
        match("(a(b)?)+", "aba");
        match("(?:(a+)b){0,2}a+c", "abaac");
        match("(?:(a+)b)*?a+c", "aac");
        match("(?:(x)?y)*", "xyy");
        match("((a)|b)+?c", "abc");
        match("([ab])*a", "baba");

        // Parts that keep their groups, as in the JDK.
        match("(?=(a+)b)?a+c", "aac");
        match("(?!(a)b)a(c)", "ac");
        match("(?:(a+)b)?+a+c", "aac");
        match("c|.(c)++a", "bc");
        match("((c))+c", "cccd");
        match("((?<!a))*+c", "bc");

        // Going back into a group.
        match("(a|ab)c", "abc");
        match("(a|ab)(c|bcd)(d*)", "abcd");
        match("x(?:a|ab)*c", "xabac");
        match("(a*)(a{2})(a*?)", "aaaa");
        match("(\\w+)-\\1", "abc-bcd", "abab-ab");
        match("(?>a+)b", "aab");
        match("(?>a+)ab", "aab");
        match("(?<=(b)c?)b", "abcbb");
        match("(?<!ab|c)\\w", "abcd");
        match("(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)(k)\\11\\1", "abcdefghijkka");
        match("(a)\\11", "aa1");

        // Surrogate pairs and line ends.
        String face = "\uD83D\uDE00";
        match(face + "{2}a", face + face + "a", face + "a");
        match("\\Qa" + face + "\\E+", "a" + face + face);
        match("[^a]x", "a" + face + "x");
        match("[^b]??", face + "b" + face);
        match("(?m)^", "", "a\n", "a\r\nb\n");
        match("(?m)^.*$", "a\nbc\r\nd");
        match("\\R\\n|a", "\r\na", "\n\n");
        match("\\R{2}", "\r\n", "\r\n\n");

        // Long inputs.
        String text = "ab".repeat(5000);
        System.out.println("x".repeat(100_000).matches("x*"));
        System.out.println("x".repeat(100_000).matches("[^y]*+"));
        System.out.println(text.matches("(ab)*") + " " + text.matches("(ab)*a"));
        System.out.println(text.substring(0, 500).matches("(a|b)*"));
        System.out.println("y".repeat(700).replaceAll("y+", "z"));
        System.out.println(("x".repeat(2000) + ",b").split("x*,").length);
        System.out.println(("a".repeat(50) + "b").matches("(a+)+"));
        System.out.println(stackOverflow("(a|b)*", "ab".repeat(2_000_000)));

        System.out.println(Arrays.toString("a1b22c333".split("(?<=\\d)(?=[a-z])")));
        System.out.println("PT1M PT2H3M PT5S".replaceAll("PT(\\d+H)?(\\d+M)?(\\d+S)?", "[$1|$2|$3]"));
        System.out.println(Duration.parse("PT1M") + " " + Duration.parse("P1DT2H-3.5S").toMillis());
        try {
            Duration.parse("1 minute");
        } catch (DateTimeParseException e) {
            System.out.println(e.getMessage() + " " + e.getParsedString() + " " + e.getErrorIndex());
        }
    }
}
