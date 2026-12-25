import java.util.Arrays;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.regex.PatternSyntaxException;

/** Flags of patterns, named groups and replacements. */
public class Patterns {
    public static void main(String[] args) {
        System.out.println(
                Pattern.compile("a.C", Pattern.CASE_INSENSITIVE | Pattern.DOTALL)
                        .matcher("A\nc")
                        .matches());
        System.out.println(Pattern.compile("^b$", Pattern.MULTILINE).matcher("a\nb\nc").find());
        System.out.println(
                Pattern.compile("a # letter\n b", Pattern.COMMENTS).matcher("ab").matches());
        Pattern literal = Pattern.compile("a.b\\E*", Pattern.LITERAL);
        System.out.println(
                literal
                        + " "
                        + literal.flags()
                        + " "
                        + literal.matcher("xa.b\\E*").find()
                        + " "
                        + literal.matcher("aab").find());
        System.out.println(
                Pattern.quote("1.5\\E+")
                        + " "
                        + "x1.5\\E+y".split(Pattern.quote("1.5\\E+")).length);
        try {
            Pattern.compile("(", Pattern.DOTALL);
        } catch (PatternSyntaxException e) {
            System.out.println(e.getMessage());
        }
        try {
            Pattern.compile("a", 4096);
        } catch (IllegalArgumentException e) {
            System.out.println(e);
        }

        Matcher matcher = Pattern.compile("(?<key>\\w+)=(?<value>\\w*)(;)?").matcher("a=1;bc=;d=e");
        System.out.println(
                matcher.groupCount() + " " + matcher.regionStart() + " " + matcher.regionEnd());
        while (matcher.find()) {
            System.out.println(
                    matcher.group("key")
                            + " "
                            + matcher.group("value")
                            + " "
                            + matcher.group(3)
                            + " "
                            + matcher.start("value")
                            + " "
                            + matcher.end("key"));
        }
        for (String name : new String[] {"key", "other"}) {
            try {
                matcher.reset();
                if (name.equals("other")) {
                    matcher.find();
                }
                matcher.group(name);
            } catch (RuntimeException e) {
                System.out.println(e);
            }
        }
        System.out.println(matcher.lookingAt() + " " + matcher.group() + " " + matcher.matches());
        System.out.println(
                matcher.replaceAll("${value}:$1")
                        + " "
                        + matcher.replaceFirst("\\$")
                        + " "
                        + "x-y".replaceAll("(?<l>\\w)-(?<r>\\w)", "${r}-${l}"));

        Matcher words = Pattern.compile("\\$\\{(\\w+)}").matcher("Hello ${name}, ${greeting}!");
        var builder = new StringBuilder("> ");
        while (words.find()) {
            words.appendReplacement(
                    builder, Matcher.quoteReplacement("$" + words.group(1).length() + "\\"));
        }
        System.out.println(words.appendTail(builder));
        var buffer = new StringBuffer();
        words.reset();
        words.find();
        words.appendReplacement(buffer, "<$1>").appendTail(buffer);
        System.out.println(buffer);
        try {
            words.reset().appendReplacement(buffer, "");
        } catch (IllegalStateException e) {
            System.out.println(e);
        }

        Pattern comma = Pattern.compile("x", Pattern.CASE_INSENSITIVE);
        System.out.println(
                Arrays.toString(comma.split("1x2X3xx"))
                        + Arrays.toString(comma.split("1x2X3xx", -1))
                        + Arrays.toString(comma.split("1x2X3xx", 2))
                        + comma.pattern());
        System.out.println(
                Pattern.compile("a|ab").matcher("ab").matches()
                        + " "
                        + Pattern.matches("a|ab", "ab"));
    }
}
