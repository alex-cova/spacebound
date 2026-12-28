import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.text.NumberFormat;
import java.text.spi.NumberFormatProvider;
import java.time.ZoneId;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Calendar;
import java.util.Comparator;
import java.util.Currency;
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
import java.util.function.Function;
import java.util.spi.LocaleServiceProvider;
import java.util.zip.Deflater;
import sun.util.locale.provider.CalendarDataUtility;
import sun.util.locale.provider.LocaleProviderAdapter;
import sun.util.locale.provider.LocaleResources;
import sun.util.locale.provider.ResourceBundleBasedAdapter;
import sun.util.locale.provider.TimeZoneNameUtility;
import sun.util.resources.LocaleData;

/**
 * Writes runtime/languages: the texts that the JDK has for each language. With JDK 21:
 *
 * <pre>java --add-exports java.base/sun.util.locale.provider=ALL-UNNAMED \
 *     --add-exports java.base/sun.util.resources=ALL-UNNAMED \
 *     scripts/GenerateLanguages.java</pre>
 *
 * <p>The time zones take a few minutes. Names of files after the command write only those.
 *
 * <p>A file starts with a line for each language: its code, then where its block starts, the size
 * of that and the size of its text. An empty line ends them. A block is the text of a language,
 * deflated with the text of English as the dictionary. The text starts with lines such as
 * {@code de_AT=de_AT de}, the parts that a locale has its texts from. A locale that is not there
 * has those of its language and script, or else of its language. The parts follow, each after a line with {@code @} and its name. All
 * languages have the part {@code root} last, and those that a JDK doesn't know have only that.
 */
public class GenerateLanguages {
    static final List<String> CALENDARS =
            List.of("buddhist.", "generic.", "islamic.", "japanese.", "roc.");

    static final Map<String, Integer> ERA_STYLES =
            Map.of(
                    "Eras", Calendar.SHORT_FORMAT,
                    "long.Eras", Calendar.LONG_FORMAT,
                    "narrow.Eras", Calendar.NARROW_FORMAT);

    static final LocaleProviderAdapter ADAPTER =
            LocaleProviderAdapter.forType(LocaleProviderAdapter.Type.CLDR);

    static final LocaleData DATA = ((ResourceBundleBasedAdapter) ADAPTER).getLocaleData();

    /** The locales of the JDK and those in their chains, by name. */
    static final Map<String, Locale> LOCALES = new TreeMap<>();

    public static void main(String[] args) throws IOException {
        if (args.length == 2 && args[0].equals("--zones")) {
            System.setOut(new PrintStream(System.out, true, StandardCharsets.UTF_8));
            zoneNames(Locale.forLanguageTag(args[1]))
                    .forEach((id, names) -> System.out.println(id + "=" + names));
            return;
        }
        for (Locale locale : Locale.getAvailableLocales()) {
            chain(locale).forEach(part -> LOCALES.put(name(part), part));
        }
        var wanted = args.length == 0 ? List.of("numbers", "compact", "dates", "names", "currencies", "zones") : List.of(args);
        for (String file : wanted) {
            switch (file) {
                case "numbers" -> write(file, GenerateLanguages::numbers, Map.of("locales", localeNames()));
                case "compact" -> write(file, GenerateLanguages::compactNumbers, Map.of());
                case "dates" -> write(file, GenerateLanguages::dates, Map.of());
                case "names" -> write(file, locale -> texts(DATA.getLocaleNames(locale)), Map.of());
                case "currencies" ->
                        write(file, locale -> texts(DATA.getCurrencyNames(locale)), Map.of());
                case "zones" -> zones();
                default -> throw new IllegalArgumentException(file);
            }
        }
    }

    /** The language, script, country and variant. The root has no name in a JDK. */
    static String name(Locale locale) {
        var name = new StringBuilder(locale.getLanguage());
        for (String more : List.of(locale.getScript(), locale.getCountry(), locale.getVariant())) {
            if (!more.isEmpty()) {
                name.append('_').append(more);
            }
        }
        return name.isEmpty() ? "root" : name.toString();
    }

    private static final Map<Locale, List<String>> CHAINS = new ConcurrentHashMap<>();

    /** The names of the locales in the chain of one, which is the first. */
    static List<String> names(Locale locale) {
        return CHAINS.computeIfAbsent(locale, key -> chain(key).stream().map(GenerateLanguages::name).toList());
    }

    static List<Locale> chain(Locale locale) {
        var chain = new ArrayList<>(((ResourceBundleBasedAdapter) ADAPTER).getCandidateLocales("", locale));
        chain.removeIf(part -> name(part).equals(name(locale)));
        chain.add(0, locale);
        return chain;
    }

    static String localeNames() {
        var names = new StringBuilder();
        for (Locale locale : Locale.getAvailableLocales()) {
            String tag = locale.toLanguageTag();
            // The tag of no_NO_NY is that of nn_NO.
            names.append(
                            Locale.forLanguageTag(tag).equals(locale)
                                    ? tag
                                    : locale.getLanguage() + "-" + locale.getCountry() + "-x-lvariant-" + locale.getVariant())
                    .append(' ');
        }
        return names.toString();
    }

    /** The source that a JDK has for a locale. For a few that is its older data. */
    static ResourceBundleBasedAdapter adapter(Class<? extends LocaleServiceProvider> provider, Locale locale) {
        return (ResourceBundleBasedAdapter) LocaleProviderAdapter.getAdapter(provider, locale);
    }

    static LocaleResources resources(Class<? extends LocaleServiceProvider> provider, Locale locale) {
        return ((LocaleProviderAdapter) adapter(provider, locale)).getLocaleResources(locale);
    }

    /** Symbols and patterns of numbers, and the symbols of currencies that are not their codes. */
    static Map<String, String> numbers(Locale locale) {
        var texts = new TreeMap<String, String>();
        var resources = resources(NumberFormatProvider.class, locale);
        texts.put("symbols", join((String[]) resources.getDecimalFormatSymbolsData()[0]));
        texts.put("patterns", join(resources.getNumberPatterns()));
        // For locales that name other digits, such as ar-EG-u-nu-latn. The older data has few.
        Map<String, String> own = texts(adapter(NumberFormatProvider.class, locale).getLocaleData().getNumberFormatData(locale));
        for (String key : DATA.getNumberFormatData(locale).keySet()) {
            if (key.endsWith(".NumberElements")) {
                texts.put(key.replace("NumberElements", "symbols"), own.getOrDefault(key, texts.get("symbols")));
            } else if (key.endsWith(".NumberPatterns")) {
                texts.put(key.replace("NumberPatterns", "patterns"), own.getOrDefault(key, texts.get("patterns")));
            }
        }
        for (Currency currency : Currency.getAvailableCurrencies()) {
            texts.put(currency.getCurrencyCode(), currency.getSymbol(locale));
        }
        return texts;
    }

    /** Short and long patterns, and the rules that say which form of one a number has. */
    static Map<String, String> compactNumbers(Locale locale) {
        var resources = resources(NumberFormatProvider.class, locale);
        var texts = new TreeMap<String, String>();
        texts.put("0", join(resources.getCNPatterns(NumberFormat.Style.SHORT)));
        texts.put("1", join(resources.getCNPatterns(NumberFormat.Style.LONG)));
        texts.put("rules", resources.getRules()[0]);
        return texts;
    }

    static Map<String, String> texts(ResourceBundle bundle) {
        var texts = new TreeMap<String, String>();
        for (String key : bundle.keySet()) {
            Object value = bundle.getObject(key);
            texts.put(key, value instanceof String[] array ? join(array) : (String) value);
        }
        return texts;
    }

    /** The names and patterns of the calendars that java.time has. */
    static Map<String, String> dates(Locale locale) {
        var texts = texts(ADAPTER.getLocaleResources(locale).getJavaTimeFormatData());
        texts.keySet()
                .removeIf(
                        key ->
                                key.contains("Number")
                                        || key.contains("generic.")
                                                && !key.matches(
                                                        "generic\\.(DateFormatItem\\..*|(Date|Time|DateTime)Patterns)")
                                        || key.contains("islamic-")
                                        || key.startsWith("field.")
                                        || key.equals("PluralRules"));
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

    static void zones() throws IOException {
        // Zones that have the same names in every locale share them.
        var names = new ConcurrentHashMap<String, Map<String, String>>();
        LOCALES.entrySet().parallelStream()
                .forEach(locale -> names.put(locale.getKey(), zoneNamesInNewJVM(locale.getValue())));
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
        var list = new StringBuilder();
        int listed = TimeZoneNameUtility.getZoneStrings(Locale.US).length;
        for (var zone : groupOf.entrySet()) {
            // An empty name is after the zones that a JDK lists.
            list.append(listed-- == 0 ? " " : "")
                    .append(zone.getKey())
                    .append(':')
                    .append(zone.getValue())
                    .append(' ');
        }
        var offsets = new StringBuilder();
        for (String id : ids) {
            String offset = TimeZoneNameUtility.explicitDstOffset(id);
            if (offset != null) {
                offsets.append(id).append(':').append(offset).append(' ');
            }
        }
        write(
                "zones",
                locale -> {
                    var texts = new TreeMap<String, String>();
                    groupOf.forEach(
                            (id, group) -> {
                                String text = names.get(name(locale)).get(id);
                                if (text != null) {
                                    texts.put(group, text);
                                }
                            });
                    return texts;
                },
                Map.of("zones", list.toString(), "summerOffsets", offsets.toString()));
    }

    /** Asking for the names in one locale can change those that a JVM gives for the next. */
    static Map<String, String> zoneNamesInNewJVM(Locale locale) {
        var names = new LinkedHashMap<String, String>();
        try {
            var process =
                    new ProcessBuilder(
                                    Path.of(System.getProperty("java.home"), "bin", "java").toString(),
                                    "-XX:TieredStopAtLevel=1",
                                    "-cp",
                                    System.getProperty("classes", "."),
                                    "--add-exports",
                                    "java.base/sun.util.locale.provider=ALL-UNNAMED",
                                    "--add-exports",
                                    "java.base/sun.util.resources=ALL-UNNAMED",
                                    System.getProperty("classes") == null
                                            ? "scripts/GenerateLanguages.java"
                                            : "GenerateLanguages",
                                    "--zones",
                                    locale.toLanguageTag())
                            .redirectError(ProcessBuilder.Redirect.INHERIT)
                            .start();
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

    static String join(String[] values) {
        var text = new StringBuilder();
        for (String value : values) {
            if (value.contains("|")) {
                throw new IllegalStateException(value);
            }
            text.append(value).append('|');
        }
        return text.toString();
    }

    /** Writes a file, with <code>more</code> texts in the part of the root. */
    static void write(String file, Function<Locale, Map<String, String>> source, Map<String, String> more)
            throws IOException {
        var all = new TreeMap<String, Map<String, String>>();
        LOCALES.forEach((name, locale) -> all.put(name, source.apply(locale)));
        var own = new TreeMap<String, Map<String, String>>();
        var ordered = new LinkedHashSet<Locale>();
        LOCALES.values().forEach(locale -> addAfterParents(locale, ordered, new HashSet<>()));
        for (Locale locale : ordered) {
            Map<String, String> texts = all.get(name(locale));
            var differing = new TreeMap<String, String>();
            own.put(name(locale), differing);
            var keys = new ArrayList<>(texts.keySet());
            // The calendars fall back to the keys without one.
            keys.sort(
                    Comparator.comparing((String key) -> withoutCalendar(key) != null)
                            .thenComparing(Comparator.naturalOrder()));
            for (String key : keys) {
                if (!texts.get(key).equals(find(own, locale, key))) {
                    differing.put(key, texts.get(key));
                }
            }
        }
        // Two locales can be in the chains of each other.
        while (ordered.stream().filter(locale -> correct(own, locale, all.get(name(locale)))).count() > 0) {}
        own.get("root").putAll(more);
        var blocks = new TreeMap<String, StringBuilder>();
        own.forEach(
                (name, texts) -> {
                    if (texts.isEmpty() && name.contains("_")) {
                        return;
                    }
                    var block = blocks.computeIfAbsent(language(name), language -> new StringBuilder());
                    if (block.isEmpty()) {
                        block.append(chains(language(name), own));
                    }
                    block.append('@').append(name).append('\n');
                    texts.forEach(
                            (key, value) -> {
                                if (key.contains("=") || (key + value).contains("\n")) {
                                    throw new IllegalStateException(key + "=" + value);
                                }
                                block.append(key).append('=').append(value).append('\n');
                            });
                });
        var index = new StringBuilder();
        var bytes = new ByteArrayOutputStream();
        byte[] english = blocks.get("en").toString().getBytes(StandardCharsets.UTF_8);
        byte[] dictionary = Arrays.copyOf(english, Math.min(english.length, 32768));
        for (var block : blocks.entrySet()) {
            byte[] text = block.getValue().toString().getBytes(StandardCharsets.UTF_8);
            byte[] deflated = deflate(text, block.getKey().equals("en") ? null : dictionary);
            index.append(block.getKey()).append(' ').append(bytes.size()).append(' ');
            index.append(deflated.length).append(' ').append(text.length).append('\n');
            bytes.writeBytes(deflated);
        }
        var directory = Files.createDirectories(Path.of("runtime/languages"));
        var whole = new ByteArrayOutputStream();
        whole.writeBytes((index + "\n").getBytes(StandardCharsets.US_ASCII));
        whole.writeBytes(bytes.toByteArray());
        Files.write(directory.resolve(file + ".dat"), whole.toByteArray());
        System.out.println(file + ": " + blocks.size() + " languages, " + whole.size() + " bytes");
    }

    private static void addAfterParents(Locale locale, Set<Locale> ordered, Set<Locale> started) {
        if (started.add(locale)) {
            chain(locale).forEach(part -> addAfterParents(part, ordered, started));
            ordered.add(locale);
        }
    }

    /** Gives a locale the texts that it would have wrong from others, and says if there are any. */
    static boolean correct(Map<String, Map<String, String>> own, Locale locale, Map<String, String> texts) {
        var keys = new TreeSet<String>();
        names(locale).forEach(part -> keys.addAll(own.get(part).keySet()));
        // The older data has fewer texts.
        keys.retainAll(texts.keySet());
        keys.removeIf(key -> texts.get(key).equals(find(own, locale, key)));
        for (String key : keys) {
            own.get(name(locale)).put(key, texts.get(key));
        }
        return !keys.isEmpty();
    }

    /** The parts of each locale of a language that has others than the language itself. */
    static String chains(String language, Map<String, Map<String, String>> own) {
        if (language.equals("root")) {
            return "";
        }
        var countries = new TreeSet<String>(List.of(Locale.getISOCountries()));
        countries.add("");
        var scripts = new TreeSet<String>(List.of(""));
        var locales = new TreeMap<String, Locale>();
        for (Locale locale : LOCALES.values()) {
            if (locale.getLanguage().equals(language)) {
                countries.add(locale.getCountry());
                scripts.add(locale.getScript());
                locales.put(name(locale), locale);
            }
        }
        for (String script : scripts) {
            for (String country : countries) {
                Locale locale =
                        new Locale.Builder().setLanguage(language).setScript(script).setRegion(country).build();
                locales.put(name(locale), locale);
            }
        }
        var chains = new TreeMap<String, String>();
        locales.forEach(
                (name, locale) -> {
                    var parts = new ArrayList<String>();
                    for (String part : names(locale)) {
                        if (!own.getOrDefault(part, Map.of()).isEmpty() && !part.equals("root")) {
                            parts.add(part);
                        }
                    }
                    chains.put(name, String.join(" ", parts));
                });
        var text = new StringBuilder();
        locales.forEach(
                (name, locale) -> {
                    String chain = chains.get(name);
                    String withoutCountry =
                            locale.getScript().isEmpty() ? language : language + "_" + locale.getScript();
                    if (name.equals(language)
                            || !chain.equals(chains.get(name.equals(withoutCountry) ? language : withoutCountry))) {
                        text.append(name).append('=').append(chain).append('\n');
                    }
                });
        return text.toString();
    }

    static String language(String name) {
        return name.split("_", 2)[0];
    }

    static byte[] deflate(byte[] text, byte[] dictionary) {
        var deflater = new Deflater(Deflater.BEST_COMPRESSION, true);
        if (dictionary != null) {
            deflater.setDictionary(dictionary);
        }
        deflater.setInput(text);
        deflater.finish();
        var bytes = new byte[text.length + 100];
        return Arrays.copyOf(bytes, deflater.deflate(bytes));
    }

    static String find(Map<String, Map<String, String>> own, Locale locale, String key) {
        for (String part : names(locale)) {
            String text = own.getOrDefault(part, Map.of()).get(key);
            if (text != null) {
                return text;
            }
        }
        String rest = withoutCalendar(key);
        return rest == null ? null : find(own, locale, rest);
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
}
