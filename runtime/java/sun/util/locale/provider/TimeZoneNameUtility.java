package sun.util.locale.provider;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Optional;
import java.util.TimeZone;
import sun.util.resources.LocaleData;

/** The names of time zones. The JDK's own class makes the same ones from several tables. */
public final class TimeZoneNameUtility {
    /** The key of the names of each zone. */
    private static final Map<String, String> KEYS = new LinkedHashMap<>();

    /** The zones that a JDK lists. */
    private static final List<String> LISTED = new ArrayList<>();

    /** The offsets of the zones that need one. */
    private static final Map<String, String> SUMMER_OFFSETS = new HashMap<>();

    static {
        String zones = LocaleData.zones();
        int listed = zones.indexOf("  ") + 1;
        add(zones.substring(0, listed), KEYS);
        LISTED.addAll(KEYS.keySet());
        add(zones.substring(listed + 1), KEYS);
        add(LocaleData.summerOffsets(), SUMMER_OFFSETS);
    }

    /** Adds each ID and the text after its ":". */
    private static void add(String zones, Map<String, String> map) {
        int start = 0;
        while (start < zones.length()) {
            int colon = zones.indexOf(':', start);
            int end = zones.indexOf(' ', colon);
            map.put(zones.substring(start, colon), zones.substring(colon + 1, end));
            start = end + 1;
        }
    }

    private TimeZoneNameUtility() {}

    public static String[][] getZoneStrings(Locale locale) {
        var strings = new String[LISTED.size()][];
        for (int i = 0; i < strings.length; i++) {
            strings[i] = retrieveDisplayNames(LISTED.get(i), locale);
        }
        return strings;
    }

    /**
     * The ID, then the long and short name of standard time, of summer time and of both. The rules
     * of a later JDK can have a zone without names, and its ID stands in for them.
     */
    public static String[] retrieveDisplayNames(String id, Locale locale) {
        var all = new String[7];
        Arrays.fill(all, id);
        String key = KEYS.get(id);
        if (key != null) {
            String[] names = LocaleData.zoneNames(locale).getStringArray(key);
            System.arraycopy(names, 0, all, 1, names.length);
        }
        return all;
    }

    public static String retrieveGenericDisplayName(String id, int style, Locale locale) {
        return retrieveDisplayNames(id, locale)[6 - style];
    }

    /** The name, or null for a zone that has only an offset. */
    public static String retrieveDisplayName(
            String id, boolean daylight, int style, Locale locale) {
        return KEYS.containsKey(id)
                ? retrieveDisplayNames(id, locale)[(daylight ? 4 : 2) - style]
                : null;
    }

    /** Only a language tag has short IDs. */
    public static Optional<String> convertLDMLShortID(String shortID) {
        return Optional.empty();
    }

    public static Optional<String> canonicalTZID(String id) {
        return Optional.ofNullable(id);
    }

    public static String explicitDstOffset(String id) {
        return SUMMER_OFFSETS.get(id);
    }
}
