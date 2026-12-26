import java.util.List;
import java.util.Locale;

/** The locale of the user, and those that language tags name. */
public class LocaleParts {
    public static void main(String[] a) {
        System.out.println(Locale.getDefault() + "|" + Locale.getDefault(Locale.Category.DISPLAY) + "|" + Locale.getDefault(Locale.Category.FORMAT));
        for (String p : "user.language user.script user.country user.variant user.language.format user.country.format user.language.display".split(" ")) System.out.println(p + " " + System.getProperty(p));
        for (String t : "de-Latn-CH-1996 zh-Hant-TW ja-JP-u-ca-japanese en-US-x-priv i-klingon sl-rozaj-biske und-Latn x-only es-419 EN_us".split(" ")) {
            Locale l = Locale.forLanguageTag(t);
            System.out.println(t + " " + l + " " + l.toLanguageTag() + " " + l.getScript() + " " + l.getVariant() + " " + l.getExtensionKeys() + " " + l.getUnicodeLocaleKeys() + " " + l.hashCode());
        }
        System.out.println(new Locale("no", "NO", "NY").toLanguageTag() + " " + new Locale("iw") + " " + Locale.of("ID", "id"));
        System.out.println(new Locale.Builder().setLanguage("sr").setScript("cyrl").setRegion("RS").setUnicodeLocaleKeyword("nu", "latn").build());
        System.out.println(Locale.getISOCountries().length + " " + Locale.getISOLanguages().length + " " + Locale.GERMANY.getISO3Country() + " " + Locale.GERMANY.getISO3Language());
        System.out.println(Locale.filter(Locale.LanguageRange.parse("de-*,en;q=0.5"), List.of(Locale.GERMANY, Locale.US, Locale.FRANCE)));
        System.out.println(Locale.US == Locale.of("en", "US")); System.out.println(Locale.US.equals(new Locale("en", "us")) + " " + Locale.US.hashCode());
        Locale.setDefault(Locale.GERMANY);
        System.out.println(String.format("%,.2f", 1234567.891) + " " + Locale.getDefault());
        Locale.setDefault(Locale.Category.FORMAT, Locale.US);
        System.out.println(String.format("%,.2f", 1234567.891) + " " + Locale.getDefault() + " " + Locale.getDefault(Locale.Category.FORMAT));
    }
}
