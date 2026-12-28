import java.util.regex.Pattern;

/** Flags that need tables of their own, with constant expressions. */
public class PatternFlags {
    public static void main(String[] args) {
        System.out.println(Pattern.compile("\u00e9+", Pattern.CANON_EQ).matcher("xe\u0301\u00e9").find());
        System.out.println(Pattern.compile("[\u00e9x]", Pattern.CANON_EQ | Pattern.CASE_INSENSITIVE).matcher("e\u0301").matches());
        System.out.println(Pattern.compile("\\w+", Pattern.UNICODE_CHARACTER_CLASS).matcher("\u03b1\u00e9").matches());
        System.out.println(Pattern.compile("\\w+").matcher("\u03b1\u00e9").matches());
        System.out.println(Pattern.compile("(?U)\\b\\d+").matcher("\u0661\u0662").matches());
        System.out.println(Pattern.compile("\\X").matcher("e\u0301x").results().count() + " " + "e\u0301x".split("\\b{g}").length);
        System.out.println("\u03c3".matches("\\N{GREEK SMALL LETTER SIGMA}") + " " + "\u03c3".matches("\\p{sc=Greek}"));
        try {
            "a".split(null);
        } catch (NullPointerException e) {
            System.out.println(e);
        }
        // More groups than bits in a long.
        System.out.println(Pattern.compile("(a)".repeat(70)).matcher("a".repeat(70)).replaceAll("$70$1"));
    }
}
