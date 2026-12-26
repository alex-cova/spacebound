import java.io.IOException;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.ZoneId;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Calendar;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.ResourceBundle;
import java.util.Set;
import java.util.TimeZone;
import java.util.TreeMap;
import java.util.TreeSet;
import java.util.concurrent.ConcurrentHashMap;
import sun.util.locale.provider.CalendarDataUtility;
import sun.util.locale.provider.LocaleProviderAdapter;
import sun.util.locale.provider.ResourceBundleBasedAdapter;
import sun.util.locale.provider.TimeZoneNameUtility;

/**
 * Writes DateTexts.java and ZoneTexts.java of runtime/java/sun/util/resources. With JDK 21:
 *
 * <pre>java --add-exports java.base/sun.util.locale.provider=ALL-UNNAMED \
 *     scripts/GenerateDateTexts.java</pre>
 *
 * <p>It takes a few minutes, and then scripts/build-runtime-classes.sh compiles them.
 */
public class GenerateDateTexts {
    /** The languages that the runtime has number formats for. */
    static final Set<String> LANGUAGES =
            Set.of("", "de", "en", "es", "fr", "it", "ja", "ko", "pt", "zh");

    static final List<String> CALENDARS =
            List.of("buddhist.", "generic.", "islamic.", "japanese.", "roc.");

    static final Map<String, Integer> ERA_STYLES =
            Map.of(
                    "Eras", Calendar.SHORT_FORMAT,
                    "long.Eras", Calendar.LONG_FORMAT,
                    "narrow.Eras", Calendar.NARROW_FORMAT);

    static final LocaleProviderAdapter ADAPTER =
            LocaleProviderAdapter.forType(LocaleProviderAdapter.Type.CLDR);

    public static void main(String[] args) throws IOException {
        if (args.length == 1) {
            System.setOut(new PrintStream(System.out, true, StandardCharsets.UTF_8));
            zoneNames(Locale.forLanguageTag(args[0]))
                    .forEach((id, names) -> System.out.println(id + "=" + names));
            return;
        }
        var locales = new TreeSet<>(Comparator.comparing(Locale::toString));
        for (Locale locale : ADAPTER.getAvailableLocales()) {
            if (LANGUAGES.contains(locale.getLanguage())) {
                locales.add(Locale.of(locale.getLanguage()));
                locales.add(Locale.of(locale.getLanguage(), locale.getCountry()));
            }
        }
        var directory = Path.of("runtime/java/sun/util/resources");
        var dates = new Texts(locales, GenerateDateTexts::dateTexts);
        Files.writeString(
                directory.resolve("DateTexts.java"),
                dates.source("DateTexts", "Names and patterns of dates", ""));

        // Zones that have the same names in every locale share them.
        var names = new ConcurrentHashMap<String, Map<String, String>>();
        Texts.withParents(locales).parallelStream()
                .forEach(locale -> names.put(locale.toString(), zoneNamesInNewJVM(locale)));
        Set<String> ids = names.get("en_US").keySet();
        var groups = new LinkedHashMap<List<String>, Integer>();
        var groupOf = new LinkedHashMap<String, String>();
        for (String id : ids) {
            var all = names.values().stream().map(ofLocale -> ofLocale.get(id)).toList();
            if (all.stream().anyMatch(Objects::nonNull)) {
                groupOf.put(
                        id, String.valueOf(groups.computeIfAbsent(all, key -> groups.size())));
            }
        }
        var zones =
                new Texts(
                        locales,
                        locale -> {
                            var texts = new TreeMap<String, String>();
                            groupOf.forEach(
                                    (id, group) -> {
                                        String text = names.get(locale.toString()).get(id);
                                        if (text != null) {
                                            texts.put(group, text);
                                        }
                                    });
                            return texts;
                        });
        var list = new StringBuilder();
        int listed = TimeZoneNameUtility.getZoneStrings(Locale.US).length;
        for (var zone : groupOf.entrySet()) {
            // An empty line is after the zones that a JDK lists.
            list.append(listed-- == 0 ? "\n" : "")
                    .append(zone.getKey())
                    .append('=')
                    .append(zone.getValue())
                    .append('\n');
        }
        Files.writeString(
                directory.resolve("ZoneTexts.java"),
                zones.source(
                        "ZoneTexts",
                        "Names of time zones",
                        "\n    /** Each zone and the key of its names. */\n"
                                + "    static final String ZONES =\n"
                                + literal(list.toString())
                                + ";\n"
                                + summerOffsets(ids)));
    }

    /** Asking for the names in one locale can change those that a JVM gives for the next. */
    static Map<String, String> zoneNamesInNewJVM(Locale locale) {
        var names = new LinkedHashMap<String, String>();
        try {
            var process = zoneNamesProcess(locale);
            for (String line : process.inputReader(StandardCharsets.UTF_8).lines().toList()) {
                int equals = line.indexOf('=');
                names.put(line.substring(0, equals), line.substring(equals + 1));
            }
            if (process.waitFor() != 0) {
                throw new IllegalStateException("no zones for " + locale);
            }
        } catch (IOException | InterruptedException e) {
            throw new IllegalStateException(e);
        }
        return names;
    }

    static Process zoneNamesProcess(Locale locale) throws IOException {
        return new ProcessBuilder(
                                Path.of(System.getProperty("java.home"), "bin", "java").toString(),
                                "--add-exports",
                                "java.base/sun.util.locale.provider=ALL-UNNAMED",
                                "scripts/GenerateDateTexts.java",
                                locale.toLanguageTag())
                        .redirectError(ProcessBuilder.Redirect.INHERIT)
                        .start();
    }

    /** The zones that a JDK lists, in that order, and then the others. */
    static Map<String, String> zoneNames(Locale locale) {
        var ids = new LinkedHashSet<String>();
        for (String[] zone : TimeZoneNameUtility.getZoneStrings(locale)) {
            ids.add(zone[0]);
        }
        ids.addAll(new TreeSet<>(ZoneId.getAvailableZoneIds()));
        ids.addAll(Arrays.asList(TimeZone.getAvailableIDs()));
        var names = new LinkedHashMap<String, String>();
        for (String id : ids) {
            String[] zone = TimeZoneNameUtility.retrieveDisplayNames(id, locale);
            if (zone != null) {
                names.put(id, join(Arrays.copyOfRange(zone, 1, zone.length)));
            }
        }
        return names;
    }

    static String summerOffsets(Set<String> ids) {
        var byOffset = new TreeMap<String, List<String>>();
        for (String id : ids) {
            String offset = TimeZoneNameUtility.explicitDstOffset(id);
            if (offset != null) {
                byOffset.computeIfAbsent(offset, key -> new ArrayList<>()).add('"' + id + '"');
            }
        }
        var text = new StringBuilder();
        text.append("\n    /** The offset that has the names of summer time, or null. */\n");
        text.append("    static String summerOffset(String id) {\n");
        text.append("        return switch (id) {\n");
        byOffset.forEach(
                (offset, zones) ->
                        text.append("            case ")
                                .append(String.join(", ", zones))
                                .append(" -> \"")
                                .append(offset)
                                .append("\";\n"));
        return text.append("            default -> null;\n        };\n    }\n").toString();
    }

    /** The names and patterns of the calendars that java.time has. */
    static Map<String, String> dateTexts(Locale locale) {
        ResourceBundle bundle = ADAPTER.getLocaleResources(locale).getJavaTimeFormatData();
        var texts = new TreeMap<String, String>();
        for (String key : bundle.keySet()) {
            if (key.contains("Number")
                    || key.contains("generic.")
                            && !key.matches(
                                    "generic\\.(DateFormatItem\\..*|(Date|Time|DateTime)Patterns)")
                    || key.contains("islamic-")
                    || key.startsWith("field.")
                    || key.equals("PluralRules")) {
                continue;
            }
            Object value = bundle.getObject(key);
            texts.put(key, value instanceof String[] array ? join(array) : (String) value);
        }
        // Dates of java.time take these from the older data of the JDK.
        ERA_STYLES.forEach(
                (key, style) -> {
                    var eras = new String[2];
                    for (int era = 0; era < 2; era++) {
                        eras[era] =
                                CalendarDataUtility.retrieveJavaTimeFieldValueName(
                                        "gregory", Calendar.ERA, era, style, locale);
                    }
                    texts.put("java.time." + key, join(eras));
                });
        return texts;
    }

    static String join(String[] values) {
        var text = new StringBuilder();
        for (String value : values) {
            if (value.contains("|") || value.contains("\n")) {
                throw new IllegalStateException(value);
            }
            text.append(value).append('|');
        }
        return text.toString();
    }

    interface Source {
        Map<String, String> of(Locale locale);
    }

    /** The texts that each locale does not have from another. */
    static class Texts {
        final Map<String, Map<String, String>> own = new TreeMap<>();
        final Map<String, String> chains = new TreeMap<>();

        Texts(Set<Locale> locales, Source source) {
            Set<Locale> ordered = withParents(locales);
            for (Locale locale : ordered) {
                Map<String, String> all = source.of(locale);
                var texts = new TreeMap<String, String>();
                own.put(locale.toString(), texts);
                var keys = new ArrayList<>(all.keySet());
                // The calendars fall back to the keys without one.
                keys.sort(
                        Comparator.comparing((String key) -> withoutCalendar(key) != null)
                                .thenComparing(Comparator.naturalOrder()));
                for (String key : keys) {
                    if (!all.get(key).equals(find(locale, key))) {
                        texts.put(key, all.get(key));
                    }
                }
            }
            for (Locale locale : ordered) {
                Map<String, String> all = source.of(locale);
                for (Locale parent : chain(locale)) {
                    for (String key : own.getOrDefault(parent.toString(), Map.of()).keySet()) {
                        if (!Objects.equals(all.get(key), find(locale, key))) {
                            throw new IllegalStateException(locale + " has another " + key);
                        }
                        if (key.startsWith("DateFormatItem.")
                                && CALENDARS.stream().anyMatch(c -> !all.containsKey(c + key))) {
                            throw new IllegalStateException(locale + " has no other " + key);
                        }
                    }
                }
            }
            own.values().removeIf(Map::isEmpty);
            // A country without data of its own can still have that of another.
            var countries = new LinkedHashSet<>(locales);
            for (Locale locale : locales) {
                for (String country : Locale.getISOCountries()) {
                    countries.add(Locale.of(locale.getLanguage(), country));
                }
            }
            for (Locale locale : countries) {
                var names = new ArrayList<String>();
                for (Locale parent : chain(locale)) {
                    if (own.containsKey(parent.toString())) {
                        names.add(parent.toString());
                    }
                }
                String chain = String.join(" ", names);
                // The others have those of their language.
                if (!locale.getCountry().isEmpty()
                        && !chain.equals(chains.get(locale.getLanguage()))) {
                    chains.put(locale.toString(), chain);
                } else if (locale.getCountry().isEmpty()) {
                    chains.put(locale.getLanguage(), chain);
                }
            }
        }

        static List<Locale> chain(Locale locale) {
            return ((ResourceBundleBasedAdapter) ADAPTER).getCandidateLocales("", locale);
        }

        /** Those locales and the ones in their chains, parents first. */
        static Set<Locale> withParents(Set<Locale> locales) {
            var ordered = new LinkedHashSet<Locale>();
            for (Locale locale : locales) {
                add(locale, ordered, new HashSet<>());
            }
            return ordered;
        }

        private static void add(Locale locale, Set<Locale> ordered, Set<Locale> started) {
            if (ordered.contains(locale) || !started.add(locale)) {
                return;
            }
            var chain = new ArrayList<>(chain(locale));
            Collections.reverse(chain);
            chain.forEach(parent -> add(parent, ordered, started));
            ordered.add(locale);
        }

        String find(Locale locale, String key) {
            for (Locale parent : chain(locale)) {
                String text = own.getOrDefault(parent.toString(), Map.of()).get(key);
                if (text != null) {
                    return text;
                }
            }
            String rest = withoutCalendar(key);
            return rest == null ? null : find(locale, rest);
        }

        String source(String name, String title, String more) {
            var text = new StringBuilder();
            text.append("// Generated by scripts/GenerateDateTexts.java from JDK ")
                    .append(Runtime.version().feature())
                    .append(". Do not edit.\n");
            text.append("package sun.util.resources;\n\n");
            text.append("/** ").append(title).append(", by locale. See LocaleTexts. */\n");
            text.append("final class ").append(name).append(" {\n");
            text.append("    private ").append(name).append("() {}\n").append(more);
            var lines = new StringBuilder("\n");
            chains.forEach(
                    (locale, chain) ->
                            lines.append(locale).append('=').append(chain).append('\n'));
            text.append("\n    /** Each locale and those whose texts it has. */\n");
            text.append("    static final String CHAINS =\n");
            text.append(literal(lines.toString())).append(";\n");
            text.append("\n    /** The texts of one of those locales. */\n");
            text.append("    static String of(String locale) {\n");
            text.append("        return switch (locale) {\n");
            own.forEach(
                    (locale, texts) -> {
                        var own = new StringBuilder();
                        texts.forEach(
                                (key, value) ->
                                        own.append(key)
                                                .append('=')
                                                .append(value)
                                                .append('\n'));
                        text.append("            case \"").append(locale).append("\" ->\n");
                        text.append(literal(own.toString())).append(";\n");
                    });
            text.append("            default -> throw new IllegalArgumentException(locale);\n");
            return text.append("        };\n    }\n}\n").toString();
        }
    }

    /** The key without the calendar that it starts with, or null. */
    static String withoutCalendar(String key) {
        String rest = key.startsWith("java.time.") ? key.substring(10) : key;
        for (String calendar : CALENDARS) {
            if (rest.startsWith(calendar)) {
                return rest.substring(calendar.length());
            }
        }
        return rest.equals(key) ? null : rest;
    }

    static String literal(String lines) {
        if (lines.getBytes(StandardCharsets.UTF_8).length > 65535) {
            throw new IllegalStateException("too long for a constant");
        }
        var text = new StringBuilder();
        for (String line : lines.split("(?<=\n)")) {
            text.append(text.isEmpty() ? "" : "\n                            + ").append('"');
            line.codePoints()
                    .forEach(
                            c -> {
                                if (c == '\n') {
                                    text.append("\\n");
                                } else if (c == '"' || c == '\\') {
                                    text.append('\\').append((char) c);
                                } else if (c < 0x7F || Character.isLetter(c)) {
                                    text.appendCodePoint(c);
                                } else {
                                    text.append(String.format("\\u%04X", c));
                                }
                            });
            text.append('"');
        }
        return "                    " + text;
    }
}
