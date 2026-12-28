package sun.util.resources;

import java.util.Locale;

/** The names of languages, scripts and countries. */
final class LocaleNameTexts {
    static OpenListResourceBundle of(Locale locale) {
        return NameTexts.of(LocaleTexts.nameParts(locale), part -> LocaleTexts.nameTexts(part), new LocaleNames());
    }
}
