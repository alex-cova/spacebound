import java.util.Arrays;
import java.util.List;
import java.util.regex.MatchResult;
import java.util.regex.Pattern;

/** Only constant regular expressions, so the build leaves out what they don't use. These use blocks of Unicode. */
public class ConstantPatterns {
    static final String TEXT = "one, two; \u03b1\u03b2 = 12 \u00e9";

    static String mark(String text, String expression) {
        return text.replaceAll(expression, "<$0>");
    }

    public static void main(String[] args) {
        System.out.println(mark(TEXT, "\\p{InGreek}+").codePoints().boxed().toList());
        System.out.println(mark("a1b22", "\\d+") + mark("x.y", "\\.") + mark("aXb", "(?i)x"));
        System.out.println(Arrays.toString("a:b::c::".split(":")) + Arrays.toString("a:b::c::".split(":", -1))
            + Arrays.toString("a:b::c".split(":", 2)) + Arrays.toString("".split(":")) + Arrays.toString("::".split(":"))
            + Arrays.toString("a.b".split("\\.")) + Arrays.toString("a}b".split("}")));
        System.out.println(Arrays.toString("a:b::c::".splitWithDelimiters(":", 0))
            + Arrays.toString("a:b::c".splitWithDelimiters(":", 2)) + Arrays.toString("a:b:".splitWithDelimiters(":", -1)));
        System.out.println(Arrays.toString("a , b,c".split("\\s*,\\s*")) + "a-b".matches("\\w-\\w") + "a-b-".replaceFirst("-", "+"));
        System.out.println(List.of("k=v", "x").stream().map(s -> s.split("=")).mapToInt(a -> a.length).sum()
            + " " + Pattern.compile("[a-c]+").matcher("xabcyb").results().map(MatchResult::group).toList()
            + " " + Pattern.compile("(?<key>\\w+)=(?<value>\\w+)").namedGroups().keySet().size());
        for (Runnable wrong : new Runnable[] {() -> "a".matches("("), () -> Pattern.compile("a**")}) {
            try {
                wrong.run();
            } catch (RuntimeException e) {
                System.out.println(e);
            }
        }
    }
}
