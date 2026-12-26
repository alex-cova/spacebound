package sun.util.resources;

import java.util.Locale;
import java.util.ResourceBundle;

/** The data of locales. A JDK has it in classes that it finds by name. */
public class LocaleData {
    public ResourceBundle getDateFormatData(Locale locale) {
        return LocaleTexts.dates(locale);
    }

    /** The names of time zones, by the keys that {@link #zones} gives. */
    public static ResourceBundle zoneNames(Locale locale) {
        return LocaleTexts.zones(locale);
    }

    /** The zones that have names. Each is before a "=", a key and the end of a line. */
    public static String zones() {
        return ZoneTexts.ZONES;
    }

    /** The offset at which a zone has the names of summer time, or null if its rules tell. */
    public static String summerOffset(String id) {
        return ZoneTexts.summerOffset(id);
    }

    /** Dates of java.time have the same data as the others. */
    public void setSupplementary(ParallelListResourceBundle formats) {}
}
