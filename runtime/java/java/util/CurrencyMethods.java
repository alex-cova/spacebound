package java.util;

import sun.util.locale.provider.CurrencyNameProviderImpl;
import sun.util.locale.provider.LocaleProviderAdapter;

/** Methods of <code>Currency</code> that ask for the one provider of names. See the README of these sources. */
final class CurrencyMethods {
    static String getDisplayName(Currency currency) {
        return getDisplayName(currency, Locale.getDefault(Locale.Category.DISPLAY));
    }

    static String getDisplayName(Currency currency, Locale locale) {
        String code = currency.getCurrencyCode();
        String name = new CurrencyNameProviderImpl(LocaleProviderAdapter.Type.CLDR, Set.of()).getDisplayName(code, locale);
        return name == null ? code : name;
    }
}
