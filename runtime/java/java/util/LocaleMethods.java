package java.util;

import java.util.spi.LocaleNameProvider;
import sun.util.locale.provider.LocaleNameProviderImpl;
import sun.util.locale.provider.LocaleProviderAdapter;

/** Methods of <code>Locale</code> that replace those of the JDK. See the README of these sources. */
final class LocaleMethods {
    /** The JDK reads all properties for the default locale. This reads those that name it. */
    static Locale initDefault() {
        return named("");
    }

    static Locale initDefault(Locale.Category category) {
        return named(category == Locale.Category.DISPLAY ? ".display" : ".format");
    }

    private static Locale named(String category) {
        return Locale.getInstance(property("user.language", category, "en"), property("user.script", category, ""),
                property("user.country", category, ""), property("user.variant", category, ""), null);
    }

    private static String property(String name, String category, String missing) {
        String value = category.isEmpty() ? null : System.getProperty(name + category);
        return value != null ? value : System.getProperty(name, missing);
    }

    /** Asks the one provider of names. The JDK's method looks for others too. */
    static String getDisplayString(Locale locale, String code, String type, Locale inLocale, int kind) {
        Objects.requireNonNull(inLocale);
        Objects.requireNonNull(code);
        if (code.isEmpty()) {
            return "";
        }
        LocaleNameProvider names = new LocaleNameProviderImpl(LocaleProviderAdapter.Type.CLDR, Set.of());
        String name = switch (kind) {
            case 0 -> names.getDisplayLanguage(code, inLocale);
            case 1 -> names.getDisplayCountry(code, inLocale);
            case 2 -> names.getDisplayVariant(code, inLocale);
            case 3 -> names.getDisplayScript(code, inLocale);
            case 4 -> names.getDisplayUnicodeExtensionKey(code, inLocale);
            default -> names.getDisplayUnicodeExtensionType(code, type, inLocale);
        };
        return name == null ? code : name;
    }
}
