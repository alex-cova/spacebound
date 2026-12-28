import java.util.List;
import java.util.Locale;
import java.util.Random;

/** Upper and lower case by the rules of Turkish, Azeri and Lithuanian, also as the default language. */
public class CaseRules {
    private static String codes(String text) {
        StringBuilder out = new StringBuilder();
        text.chars().forEach(c -> out.append(c < 0x7F ? String.valueOf((char) c) : "<" + Integer.toHexString(c) + ">"));
        return out.toString();
    }

    public static void main(String[] args) {
        List<String> texts = List.of(
                "TITLE", "title", "I\u0307stanbul", "I\u0323\u0307", "I\u0301\u0307", "\u0130\u0131iI", "J\u0301 I\u0300 \u012e\u0303",
                "\u00cc\u00cd\u0128", "i\u0307\u0301", "j\u0323\u0307", "\u012f\u0307", "i\u0301\u0307", "\u0456\u0307 \u1e2d\u0307 \u1ecb\u0307",
                "\u039f\u03a3 \u03a3", "stra\u00dfe \ufb01", "I", "\u0307", "\ud801\udc00\u0307I\ud834\udd65\u0307", "I\ud834\udd85\u0307 i\ud834\udd65\u0307");
        List<Locale> locales = List.of(
                Locale.forLanguageTag("tr"), Locale.forLanguageTag("az-Latn-AZ"), Locale.forLanguageTag("lt-LT"), Locale.ROOT,
                Locale.forLanguageTag("trv"));
        for (Locale locale : locales) {
            for (String text : texts) {
                System.out.println(locale + " " + codes(text.toLowerCase(locale)) + " " + codes(text.toUpperCase(locale)));
            }
        }
        // Any order of the letters and accents that the rules name.
        int[] parts = {'I', 'i', 'J', 'j', 0x307, 0x300, 0x301, 0x303, 0x323, 0x130, 0x131, 0x12E, 0x12F, 0xCC, 0xCD, 0x128, 0x3A3, 'a', ' ', 0x1D165,
                0x456, 0x10400};
        Random random = new Random(11);
        long hash = 7;
        for (int i = 0; i < 20_000; i++) {
            StringBuilder text = new StringBuilder();
            for (int j = random.nextInt(7); j >= 0; j--) {
                text.appendCodePoint(parts[random.nextInt(parts.length)]);
            }
            Locale locale = locales.get(i % locales.size());
            hash = hash * 31 + text.toString().toLowerCase(locale).hashCode();
            hash = hash * 31 + text.toString().toUpperCase(locale).hashCode();
        }
        System.out.println(hash);

        System.out.println("TITLE".toLowerCase() + " title".toUpperCase());
        Locale before = Locale.getDefault();
        Locale.setDefault(locales.get(0));
        System.out.println(codes("TITLE".toLowerCase() + " title".toUpperCase()) + String.format(" %S", "title").length());
        System.out.println("TITLE".equalsIgnoreCase("title") + " " + Locale.forLanguageTag("ID") + " " + Locale.of("IT", "it"));
        Locale.setDefault(before);
        System.out.println("TITLE".toLowerCase() + " title".toUpperCase());
    }
}
