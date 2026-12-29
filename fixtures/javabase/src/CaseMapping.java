import java.util.Locale;

/** The case rules of Turkish, Azeri and Lithuanian, for every code point in the contexts they ask about. */
public class CaseMapping {
    private static final String[] BEFORE = {"", "I", "i", "j", "I\u0323", "i\u0323", "i\u0301", "Ix", "\u0391"};
    private static final String[] AFTER = {"", "\u0307", "\u0300", "\u0323\u0307", "\u0323\u0301", "x\u0307"};

    public static void main(String[] args) {
        for (String tag : new String[] {"tr", "az", "lt", "en", ""}) {
            Locale locale = Locale.forLanguageTag(tag);
            long lower = 0;
            long upper = 0;
            for (int c = 0; c <= 0x2FFFF; c++) {
                // Each context for the letters with rules, one for the others.
                boolean all = c < 0x500 || c >= 0x1D00 && c < 0x2100;
                for (int b = 0; b < (all ? BEFORE.length : 2); b++) {
                    for (int a = 0; a < (all ? AFTER.length : 2); a++) {
                        String text = BEFORE[b] + Character.toString(c) + AFTER[a];
                        lower = 31 * lower + text.toLowerCase(locale).hashCode();
                        upper = 31 * upper + text.toUpperCase(locale).hashCode();
                    }
                }
            }
            System.out.println("'" + tag + "' " + lower + " " + upper);
        }
        for (String text : new String[] {"DİYARBAKIR", "I\u0307 I İ i ı", "\u00cc \u00cd \u0128 J\u0301 \u012e\u0303"}) {
            for (String tag : new String[] {"tr", "lt"}) {
                Locale locale = Locale.forLanguageTag(tag);
                text.toLowerCase(locale).chars().forEach(u -> System.out.print(Integer.toHexString(u) + " "));
                System.out.println();
                text.toUpperCase(locale).chars().forEach(u -> System.out.print(Integer.toHexString(u) + " "));
                System.out.println();
            }
        }
    }
}
