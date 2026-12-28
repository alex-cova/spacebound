package sun.util.resources;

import java.util.ListResourceBundle;
import java.util.Locale;
import java.util.ResourceBundle;
import sun.util.locale.provider.LocaleProviderAdapter;

/** The data of locales. A JDK has it in classes that it finds by name. */
public class LocaleData {
    private static final ResourceBundle EMPTY = new EmptyBundle();

    public LocaleData() {}

    public LocaleData(LocaleProviderAdapter.Type type) {}

    private static final class EmptyBundle extends ListResourceBundle {
        @Override
        protected Object[][] getContents() {
            return new Object[0][0];
        }
    }

    private static final class EmptyTimeZoneNames extends TimeZoneNamesBundle {
        @Override
        protected Object[][] getContents() {
            return new Object[0][0];
        }
    }

    public ResourceBundle getCalendarData(Locale locale) {
        return LocaleTexts.dates(locale);
    }

    public TimeZoneNamesBundle getTimeZoneNames(Locale locale) {
        return new EmptyTimeZoneNames();
    }

    public ResourceBundle getBreakIteratorInfo(Locale locale) {
        return EMPTY;
    }

    public ResourceBundle getBreakIteratorResources(Locale locale) {
        return EMPTY;
    }

    public ResourceBundle getNumberFormatData(Locale locale) {
        return EMPTY;
    }

    public static ResourceBundle getBundle(String baseName, Locale locale) {
        return ResourceBundle.getBundle(baseName, locale);
    }

    public ResourceBundle getDateFormatData(Locale locale) {
        return LocaleTexts.dates(locale);
    }

    /** The names of time zones, by the keys that {@link #zones} gives. */
    public static ResourceBundle zoneNames(Locale locale) {
        return LocaleTexts.zones(locale);
    }

    /**
     * The zones that have names, each with a ":", the key of its names and a space after it. Two
     * spaces are after those that a JDK lists.
     */
    public static String zones() {
        return LocaleTexts.zones(Locale.ROOT).getString("zones");
    }

    /** The offsets at which zones have the names of summer time where their rules don't tell. */
    public static String summerOffsets() {
        return LocaleTexts.zones(Locale.ROOT).getString("summerOffsets");
    }

    /** The order of letters, from the classes that the JDK has for a language and few countries. */
    public ResourceBundle getCollationData(Locale locale) {
        try {
            return (ResourceBundle) collation(locale).getConstructor().newInstance();
        } catch (ReflectiveOperationException e) {
            throw new InternalError(e);
        }
    }

    private static Class<?> collation(Locale locale) throws ClassNotFoundException {
        switch (locale.getLanguage() + "_" + locale.getCountry()) {
            case "zh_TW":
                return Class.forName("sun.text.resources.ext.CollationData_zh_TW");
            case "zh_HK":
                return Class.forName("sun.text.resources.ext.CollationData_zh_HK");
            default:
        }
        return switch (locale.getLanguage()) {
            case "ar" -> Class.forName("sun.text.resources.ext.CollationData_ar");
            case "be" -> Class.forName("sun.text.resources.ext.CollationData_be");
            case "bg" -> Class.forName("sun.text.resources.ext.CollationData_bg");
            case "ca" -> Class.forName("sun.text.resources.ext.CollationData_ca");
            case "cs" -> Class.forName("sun.text.resources.ext.CollationData_cs");
            case "da" -> Class.forName("sun.text.resources.ext.CollationData_da");
            case "el" -> Class.forName("sun.text.resources.ext.CollationData_el");
            case "es" -> Class.forName("sun.text.resources.ext.CollationData_es");
            case "et" -> Class.forName("sun.text.resources.ext.CollationData_et");
            case "fi" -> Class.forName("sun.text.resources.ext.CollationData_fi");
            case "fr" -> Class.forName("sun.text.resources.ext.CollationData_fr");
            case "he" -> Class.forName("sun.text.resources.ext.CollationData_he");
            case "hi" -> Class.forName("sun.text.resources.ext.CollationData_hi");
            case "hr" -> Class.forName("sun.text.resources.ext.CollationData_hr");
            case "hu" -> Class.forName("sun.text.resources.ext.CollationData_hu");
            case "is" -> Class.forName("sun.text.resources.ext.CollationData_is");
            case "ja" -> Class.forName("sun.text.resources.ext.CollationData_ja");
            case "ko" -> Class.forName("sun.text.resources.ext.CollationData_ko");
            case "lt" -> Class.forName("sun.text.resources.ext.CollationData_lt");
            case "lv" -> Class.forName("sun.text.resources.ext.CollationData_lv");
            case "mk" -> Class.forName("sun.text.resources.ext.CollationData_mk");
            case "no" -> Class.forName("sun.text.resources.ext.CollationData_no");
            case "pl" -> Class.forName("sun.text.resources.ext.CollationData_pl");
            case "ro" -> Class.forName("sun.text.resources.ext.CollationData_ro");
            case "ru" -> Class.forName("sun.text.resources.ext.CollationData_ru");
            case "sk" -> Class.forName("sun.text.resources.ext.CollationData_sk");
            case "sl" -> Class.forName("sun.text.resources.ext.CollationData_sl");
            case "sq" -> Class.forName("sun.text.resources.ext.CollationData_sq");
            case "sr" -> Class.forName("sun.text.resources.ext.CollationData_sr");
            case "sv" -> Class.forName("sun.text.resources.ext.CollationData_sv");
            case "th" -> Class.forName("sun.text.resources.ext.CollationData_th");
            case "tr" -> Class.forName("sun.text.resources.ext.CollationData_tr");
            case "uk" -> Class.forName("sun.text.resources.ext.CollationData_uk");
            case "vi" -> Class.forName("sun.text.resources.ext.CollationData_vi");
            case "zh" -> Class.forName("sun.text.resources.ext.CollationData_zh");
            case "nb", "nn" -> Class.forName("sun.text.resources.ext.CollationData_no");
            default -> Class.forName("sun.text.resources.CollationData");
        };
    }

    public OpenListResourceBundle getLocaleNames(Locale locale) {
        return LocaleNameTexts.of(locale);
    }

    public OpenListResourceBundle getCurrencyNames(Locale locale) {
        return CurrencyNameTexts.of(locale);
    }

    /** Dates of java.time have the same data as the others. */
    public void setSupplementary(ParallelListResourceBundle formats) {}
}
