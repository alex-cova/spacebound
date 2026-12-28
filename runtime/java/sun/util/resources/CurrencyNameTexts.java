package sun.util.resources;

import java.util.Locale;

/** The names of currencies. */
final class CurrencyNameTexts {
    static OpenListResourceBundle of(Locale locale) {
        return NameTexts.of(LocaleTexts.currencyParts(locale), part -> LocaleTexts.currencyTexts(part), new CurrencyNames());
    }
}
