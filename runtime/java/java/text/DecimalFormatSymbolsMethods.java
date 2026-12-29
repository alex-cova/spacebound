package java.text;

import java.util.Locale;

/** Methods of <code>DecimalFormatSymbols</code> that replace those of the JDK. */
final class DecimalFormatSymbolsMethods {
    /** The JDK asks its providers, which are not in the program. */
    static Locale[] getAvailableLocales() {
        return Locale.getAvailableLocales();
    }
}
