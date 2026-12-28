package sun.util.resources;

import java.util.Collections;
import java.util.Enumeration;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.ResourceBundle;
import java.util.concurrent.ConcurrentHashMap;

/**
 * The names and patterns of dates and time zones in one locale. DateTexts and ZoneTexts have them
 * for some languages, and another language ends the program.
 */
final class LocaleTexts extends ResourceBundle {
    private static final Map<String, LocaleTexts> DATES = new ConcurrentHashMap<>();
    private static final Map<String, LocaleTexts> ZONES = new ConcurrentHashMap<>();
    private static final String[] CALENDARS = {
        "buddhist.", "generic.", "islamic.", "japanese.", "roc."
    };

    private final Map<String, String> texts = new HashMap<>();

    static LocaleTexts dates(Locale locale) {
        return DATES.computeIfAbsent(
                name(locale),
                name -> {
                    var bundle = new LocaleTexts();
                    for (String part : parts(DateTexts.CHAINS, locale)) {
                        bundle.add(DateTexts.of(part));
                    }
                    return bundle;
                });
    }

    static LocaleTexts zones(Locale locale) {
        return ZONES.computeIfAbsent(
                name(locale),
                name -> {
                    var bundle = new LocaleTexts();
                    for (String part : parts(ZoneTexts.CHAINS, locale)) {
                        bundle.add(ZoneTexts.of(part));
                    }
                    return bundle;
                });
    }

    private static String name(Locale locale) {
        String country = locale.getCountry();
        return country.isEmpty() ? locale.getLanguage() : locale.getLanguage() + "_" + country;
    }

    /** Ends the program for a locale whose language has no texts here. */
    static void check(Locale locale) {
        parts(DateTexts.CHAINS, locale);
    }

    /** The names of the locales that have texts, those of the language if there is no other. */
    private static String[] parts(String chains, Locale locale) {
        int start = chains.indexOf("\n" + name(locale) + "=");
        if (start < 0) {
            start = chains.indexOf("\n" + locale.getLanguage() + "=");
        }
        if (start < 0) {
            unsupported(locale);
        }
        return chains.substring(chains.indexOf('=', start) + 1, chains.indexOf('\n', start + 1))
                .split(" ", -1);
    }

    /** Ends the program. */
    private static native void unsupported(Locale locale);

    /** Adds the texts that no locale before this one has. */
    private void add(String lines) {
        for (int start = 0; start < lines.length(); ) {
            int end = lines.indexOf('\n', start);
            int equals = lines.indexOf('=', start);
            texts.putIfAbsent(lines.substring(start, equals), lines.substring(equals + 1, end));
            start = end + 1;
        }
    }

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
