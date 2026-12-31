package sun.util.locale.provider;

import java.text.spi.CollatorProvider;
import java.text.spi.DateFormatProvider;
import java.text.spi.DateFormatSymbolsProvider;
import java.time.format.DateTimeFormatterPatternProvider;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.spi.CalendarNameProvider;
import java.util.spi.LocaleServiceProvider;
import sun.text.spi.JavaTimeDateTimePatternProvider;
import sun.util.resources.LocaleData;

/** The one source of data for dates in a locale. A JDK can have others. */
public final class LocaleProviderAdapter implements ResourceBundleBasedAdapter {
    public enum Type {
        JRE,
        CLDR,
        /** What JDKs from 22 on call <code>JRE</code> where they compare. No adapter here has it. */
        FALLBACK;

        public String getAdapterClassName() {
            return "sun.util.locale.provider." + name() + "LocaleProviderAdapter";
        }

        public String getUtilResourcesPackage() {
            return "sun.util.resources";
        }

        public String getTextResourcesPackage() {
            return "sun.text.resources";
        }
    }

    private static final LocaleProviderAdapter INSTANCE = new LocaleProviderAdapter();

    private final LocaleData data = new LocaleData();
    private final Map<Locale, LocaleResources> resources = new ConcurrentHashMap<>();

    private LocaleProviderAdapter() {}

    public static LocaleProviderAdapter forType(Type type) {
        return INSTANCE;
    }

    public static List<Type> getAdapterPreference() {
        return List.of(Type.JRE, Type.CLDR);
    }

    public static Locale[] toLocaleArray(Set<String> tags) {
        return tags.stream().map(tag -> Locale.forLanguageTag(tag.replace('_', '-'))).toArray(Locale[]::new);
    }

    public static LocaleProviderAdapter forJRE() {
        return INSTANCE;
    }

    public static LocaleProviderAdapter getResourceBundleBased() {
        return INSTANCE;
    }

    public static LocaleProviderAdapter getAdapter(
            Class<? extends LocaleServiceProvider> provider, Locale locale) {
        return INSTANCE;
    }

    public Type getAdapterType() {
        return Type.CLDR;
    }

    public boolean isSupportedProviderLocale(Locale locale, Set<String> tags) {
        return true;
    }

    public DateFormatProvider getDateFormatProvider() {
        return new DateFormatProviderImpl(Type.CLDR, Set.of());
    }

    public DateFormatSymbolsProvider getDateFormatSymbolsProvider() {
        return new DateFormatSymbolsProviderImpl(Type.CLDR, Set.of());
    }

    public CollatorProvider getCollatorProvider() {
        return new CollatorProviderImpl(Type.CLDR, Set.of());
    }

    public CalendarNameProvider getCalendarNameProvider() {
        return new CalendarNameProviderImpl(Type.CLDR, Set.of());
    }

    public JavaTimeDateTimePatternProvider getJavaTimeDateTimePatternProvider() {
        return new JavaTimeDateTimePatternImpl(Type.CLDR, Set.of());
    }

    /** What JDK 27 asks for in place of the above. */
    public DateTimeFormatterPatternProvider getDateTimeFormatterPatternProvider() {
        return new DateTimeFormatterPatternProviderImpl(Type.CLDR, Set.of());
    }

    public LocaleResources getLocaleResources(Locale locale) {
        return resources.computeIfAbsent(locale, key -> new LocaleResources(this, key));
    }

    @Override
    public LocaleData getLocaleData() {
        return data;
    }

    /** The data of a locale includes that of its parents. */
    @Override
    public List<Locale> getCandidateLocales(String baseName, Locale locale) {
        return List.of(locale);
    }
}
