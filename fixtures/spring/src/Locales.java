import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;

/** Locales that a program makes. */
@SuppressWarnings("deprecation")
public class Locales {
    public static void main(String[] args) {
        Locale[] locales = {
            new Locale("ES"),
            new Locale("es", "mx"),
            new Locale("no", "NO", "NY"),
            new Locale("", "DE"),
            new Locale("iw"),
            Locale.forLanguageTag("en-US"),
            Locale.forLanguageTag("fr"),
            new Locale("", ""),
        };
        Map<Object, String> names = new HashMap<>();
        for (Locale locale : locales) {
            names.put(locale, locale.toString());
            System.out.println(
                    "["
                            + locale
                            + "] "
                            + locale.getLanguage()
                            + "/"
                            + locale.getCountry()
                            + "/"
                            + locale.getVariant()
                            + "/"
                            + locale.getScript()
                            + " "
                            + locale.hashCode());
        }
        System.out.println(
                names.get(new Locale("ES", "MX")) + " " + names.get(Locale.US) + " " + names);
        System.out.println(
                locales[5].equals(Locale.US)
                        + " "
                        + (locales[5] == Locale.US)
                        + " "
                        + new Locale("en", "US").equals(Locale.US)
                        + " "
                        + (new Locale("en", "US") == Locale.US));
        for (String tag :
                new String[] {"en", "en-US", "EN-us", "es-419", "und", "", "en_US", "x", "de-1"}) {
            Locale locale = Locale.forLanguageTag(tag);
            System.out.println(tag + " [" + locale + "] " + locale.toLanguageTag());
        }
        System.out.println(
                new Locale("", "DE").toLanguageTag()
                        + " "
                        + String.format(new Locale("de", "DE"), "%,.2f", 1234.5));
        List<Locale> available = Arrays.asList(Locale.getAvailableLocales());
        System.out.println(
                available.containsAll(
                                List.of(
                                        Locale.ROOT,
                                        Locale.US,
                                        Locale.ENGLISH,
                                        Locale.GERMANY,
                                        Locale.TAIWAN,
                                        new Locale("es", "MX"),
                                        new Locale("pt", "BR")))
                        + " "
                        + available.contains(new Locale("xx"))
                        + " "
                        + (Set.copyOf(available).size() == available.size()));
        try {
            new Locale(null);
        } catch (NullPointerException e) {
            System.out.println("null");
        }
    }
}
