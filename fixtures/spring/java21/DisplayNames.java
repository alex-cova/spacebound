import java.util.Currency;
import java.util.List;
import java.util.Locale;

/** Names of languages, countries and currencies, in the languages that dates have too. */
public class DisplayNames {
    public static void main(String[] args) {
        List<Locale> readers = List.of(
                Locale.ROOT, Locale.US, Locale.UK, Locale.forLanguageTag("en-AU"), Locale.GERMANY, Locale.forLanguageTag("de-CH"),
                Locale.FRANCE, Locale.CANADA_FRENCH, Locale.ITALY, Locale.JAPAN, Locale.KOREA, Locale.forLanguageTag("es"),
                Locale.forLanguageTag("es-MX"), Locale.forLanguageTag("pt-BR"), Locale.forLanguageTag("pt-PT"),
                Locale.forLanguageTag("pt-AO"), Locale.SIMPLIFIED_CHINESE, Locale.TRADITIONAL_CHINESE,
                Locale.forLanguageTag("zh-HK"));
        List<Locale> named = List.of(
                Locale.GERMANY, Locale.forLanguageTag("sr-Latn-RS"), Locale.forLanguageTag("zh-Hant-TW"),
                Locale.forLanguageTag("sl-IT-nedis"), Locale.forLanguageTag("th-TH-u-ca-buddhist-nu-thai"), Locale.of("xx", "YY"));
        List<Currency> currencies = List.of(
                Currency.getInstance("USD"), Currency.getInstance("EUR"), Currency.getInstance("JPY"), Currency.getInstance("MXN"));
        for (Locale reader : readers) {
            System.out.println("in " + reader.toLanguageTag());
            for (Locale each : named) {
                System.out.println("  " + each.getDisplayLanguage(reader) + " | " + each.getDisplayScript(reader) + " | "
                        + each.getDisplayCountry(reader) + " | " + each.getDisplayVariant(reader) + " | "
                        + each.getDisplayName(reader));
            }
            for (Currency each : currencies) {
                System.out.println("  " + each.getDisplayName(reader) + " " + each.getSymbol(reader));
            }
        }
        System.out.println(Locale.US.getDisplayName() + " " + currencies.get(0).getDisplayName());
    }
}
