package java.text;

import java.util.Locale;

/** Methods of <code>NumberFormat</code> that replace those of the JDK. */
final class NumberFormatMethods {
    /** The JDK asks its providers, which are not in the program. */
    static Locale[] getAvailableLocales() {
        return Locale.getAvailableLocales();
    }
}
