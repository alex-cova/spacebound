package sun.util.resources;

import java.util.Collections;
import java.util.Enumeration;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.ResourceBundle;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.Function;

/**
 * The names and patterns of dates and time zones in one locale, as a JDK has them. The files in
 * runtime/languages have the texts.
 */
final class LocaleTexts extends ResourceBundle {
    private static final Map<String, LocaleTexts> DATES = new ConcurrentHashMap<>();
    private static final Map<String, LocaleTexts> ZONES = new ConcurrentHashMap<>();
    private static final String[] CALENDARS = {
        "buddhist.", "generic.", "islamic.", "japanese.", "roc."
    };

    private final Map<String, String> texts = new HashMap<>();

    static LocaleTexts dates(Locale locale) {
        return DATES.computeIfAbsent(dateParts(locale), parts -> new LocaleTexts(parts, part -> dateTexts(part)));
    }

    static LocaleTexts zones(Locale locale) {
        return ZONES.computeIfAbsent(zoneParts(locale), parts -> new LocaleTexts(parts, part -> zoneTexts(part)));
    }

    /** The texts of each part, but only those that no part before it has. */
    private LocaleTexts(String parts, Function<String, String[]> source) {
        for (int start = 0; start < parts.length(); start = parts.indexOf(' ', start) + 1) {
            String[] all = source.apply(parts.substring(start, parts.indexOf(' ', start)));
            for (int i = 0; i < all.length; i += 2) {
                texts.putIfAbsent(all[i], all[i + 1]);
            }
        }
    }

    /** The names of the parts that a locale has its texts from, with a space after each. */
    static native String dateParts(Locale locale);

    static native String zoneParts(Locale locale);

    static native String nameParts(Locale locale);

    static native String currencyParts(Locale locale);

    /** Each key of a part, and its text after it. */
    static native String[] dateTexts(String part);

    static native String[] zoneTexts(String part);

    static native String[] nameTexts(String part);

    static native String[] currencyTexts(String part);

    @Override
    public boolean containsKey(String key) {
        return handleGetObject(key) != null;
    }

    @Override
    protected Object handleGetObject(String key) {
        String text = texts.get(key);
        if (text == null) {
            String rest = withoutCalendar(key);
            return rest == null ? null : handleGetObject(rest);
        }
        return text.endsWith("|") ? text.substring(0, text.length() - 1).split("\\|", -1) : text;
    }

    /** The key without the calendar that it starts with, or null. */
    private static String withoutCalendar(String key) {
        String rest = key.startsWith("java.time.") ? key.substring(10) : key;
        for (String calendar : CALENDARS) {
            if (rest.startsWith(calendar)) {
                return rest.substring(calendar.length());
            }
        }
        return rest.equals(key) ? null : rest;
    }

    @Override
    public Enumeration<String> getKeys() {
        return Collections.enumeration(texts.keySet());
    }
}
