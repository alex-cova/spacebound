package java.util;

import sun.util.locale.BaseLocale;
import sun.util.locale.LocaleExtensions;
import sun.util.locale.LocaleMatcher;

/** Methods of <code>Locale</code> that the runtime does not have. See the README of these sources. */
final class LocaleMethods {
    static BaseLocale getBaseLocale(Locale locale) {
        return BaseLocale.getInstance(locale.getLanguage(), locale.getScript(), locale.getCountry(), locale.getVariant());
    }

    static Locale getInstance(String language, String country, String variant) {
        return new Locale(language, country, variant);
    }

    static Locale getInstance(String language, String script, String country, String variant, LocaleExtensions extensions) {
        if (!script.isEmpty() || extensions != null) {
            throw new UnsupportedOperationException(
                    "Spacebound has no locales with a script or extensions: " + language + " " + script);
        }
        return new Locale(language, country, variant);
    }

    static Locale getInstance(BaseLocale base, LocaleExtensions extensions) {
        return getInstance(base.getLanguage(), base.getScript(), base.getRegion(), base.getVariant(), extensions);
    }

    static List<Locale> filter(
            List<Locale.LanguageRange> ranges, Collection<Locale> locales, Locale.FilteringMode mode) {
        return LocaleMatcher.filter(ranges, locales, mode);
    }

    static List<Locale> filter(List<Locale.LanguageRange> ranges, Collection<Locale> locales) {
        return filter(ranges, locales, Locale.FilteringMode.AUTOSELECT_FILTERING);
    }

    static List<String> filterTags(
            List<Locale.LanguageRange> ranges, Collection<String> tags, Locale.FilteringMode mode) {
        return LocaleMatcher.filterTags(ranges, tags, mode);
    }

    static List<String> filterTags(List<Locale.LanguageRange> ranges, Collection<String> tags) {
        return filterTags(ranges, tags, Locale.FilteringMode.AUTOSELECT_FILTERING);
    }

    static Locale lookup(List<Locale.LanguageRange> ranges, Collection<Locale> locales) {
        return LocaleMatcher.lookup(ranges, locales);
    }

    static String lookupTag(List<Locale.LanguageRange> ranges, Collection<String> tags) {
        return LocaleMatcher.lookupTag(ranges, tags);
    }
}
