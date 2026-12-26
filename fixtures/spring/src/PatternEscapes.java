import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Escapes in patterns, also at the ends of a range, and what is said about patterns that are wrong. */
public class PatternEscapes {
    private static final String[] ESCAPES = {
        "[\\x00-\\x1f]", "[\\t-\\r]", "[^\\x20-\\x7E]", "[\\x41-\\x43c-\\u0065]", "[\\060-\\071]",
        "[\\x{1F600}-\\x{1F64F}]", "[\\uD83D\\uDE00-\\uD83D\\uDE4F]", "[\\a-\\cM]", "[\\--\\/]", "[\\]-a]", "\\077",
        "\\0101", "\\0477", "\\e", "\\cA", "\\x{e9}", "[\\[\\]\\-]", "[+\\-*/]", "[a\\-c]", "[-a]", "[a-]", "[\\w-]", "\\_",
    };
    private static final String[] MISTAKES = {
        "a(b", "[a-", "[b-a]", "[a", "x{2,1}", "x{", "x{a}", "x{2", "x{2a", "x{2,a}", "x{2,3", "{", "*a", "a**",
        "(?<n>a)(?<n>b)", "\\", "a)", "[[:x]", "(?z)", "\\k<q>", "[a-\\", "x{99999999999}", "a{2147483648}", "(?<1>a)",
        "[z-\\d]", "[a-\\w]", "a{,3}", "\\x4", "\\xg", "\\x{}", "\\x{41", "\\x{110000}", "\\u12", "\\u123g", "\\0", "\\08",
        "\\c", "\\y", "[\\y]", "[a-\\y]", "[\\b]", "\\i",
    };

    public static void main(String[] args) {
        StringBuilder all = new StringBuilder();
        for (int i = 0; i < 130; i++) {
            all.append((char) i);
        }
        all.append("\u00e9\u2028\ud83d\ude00\ud83d\ude4f");
        for (String text : ESCAPES) {
            Matcher matcher = Pattern.compile(text).matcher(all);
            StringBuilder found = new StringBuilder(text);
            while (matcher.find()) {
                found.append(' ').append(matcher.group().codePointAt(0));
            }
            System.out.println(found);
        }
        for (String text : MISTAKES) {
            try {
                Pattern.compile(text);
                System.out.println(text + " is fine");
            } catch (IllegalArgumentException e) {
                System.out.println(e.getMessage());
            }
        }
        System.out.println("x".repeat(5).replaceAll("x{2,}", "y") + Pattern.matches("x{3}", "xxx"));
    }
}
