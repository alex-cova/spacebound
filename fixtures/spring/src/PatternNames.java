import java.util.regex.Pattern;
import java.util.regex.PatternSyntaxException;

/** The names of blocks, scripts and emoji in {@code \p{...}}. */
public class PatternNames {
    static String sample() {
        StringBuilder text = new StringBuilder();
        for (int ch = 0; ch <= Character.MAX_CODE_POINT; ch += ch < 0x600 ? 1 : 97) {
            if (ch < Character.MIN_SURROGATE || ch > Character.MAX_SURROGATE) {
                text.appendCodePoint(ch);
            }
        }
        for (int ch = 0x1F300; ch < 0x1FB00; ch += 3) {
            text.appendCodePoint(ch);
        }
        return text.toString();
    }

    public static void main(String[] args) {
        String sample = sample();
        String[] patterns = {
            "\\P{InBasic_Latin}", "\\p{InBasicLatin}", "\\p{Inbasic latin}", "\\p{InLatin-1 Supplement}",
            "\\p{block=Hiragana}", "\\p{blk=CJK_UNIFIED_IDEOGRAPHS}", "\\p{InGreek}", "\\p{InSURROGATES_AREA}",
            "\\p{IsLatin}", "\\p{IsLatn}", "\\p{script=Greek}", "\\p{sc=Cyrl}", "\\P{IsHan}", "\\p{IsCommon}",
            "\\p{IsUnknown}", "\\p{IsIdeographic}", "\\p{IsEmoji}", "\\p{IsEmoji_Presentation}",
            "\\p{IsEmoji_Modifier}", "\\p{IsEmoji_Modifier_Base}", "\\p{IsEmoji_Component}",
            "\\p{IsExtended_Pictographic}", "\\p{gc=Lu}", "[\\p{IsGreek}&&\\p{Lu}]",
            "[^\\p{IsLatin}\\p{InCyrillic}]", "(?i)\\p{IsGreek}",
            "\\p{InNoSuch}", "\\p{In}", "\\p{IsNoSuch}", "\\p{NoSuch}", "\\p{sc=NoSuch}", "\\p{Foo=Bar}",
        };
        for (String pattern : patterns) {
            try {
                String rest = Pattern.compile(pattern).matcher(sample).replaceAll("");
                System.out.println(pattern + " " + rest.length() + " " + rest.hashCode());
            } catch (PatternSyntaxException e) {
                System.out.println(e.getMessage());
            }
        }
        System.out.println("héllo wörld".replaceAll("\\P{InBasic_Latin}", "?"));
    }
}
