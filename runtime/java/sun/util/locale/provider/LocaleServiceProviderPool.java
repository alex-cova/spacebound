package sun.util.locale.provider;

import java.util.Arrays;
import java.util.Locale;
import java.util.stream.Stream;
import java.util.spi.CalendarNameProvider;
import java.util.spi.LocaleServiceProvider;

/** Gives the one provider of the names in a calendar. */
public final class LocaleServiceProviderPool {
    private static final LocaleServiceProviderPool INSTANCE = new LocaleServiceProviderPool();

    private final CalendarNameProvider names =
            LocaleProviderAdapter.forJRE().getCalendarNameProvider();

    private LocaleServiceProviderPool() {}

    public static LocaleServiceProviderPool getPool(
            Class<? extends LocaleServiceProvider> provider) {
        return INSTANCE;
    }

    public Locale[] getAvailableLocales() {
        return getAllAvailableLocales();
    }

    /** The locales that numbers and dates have texts for. */
    public Stream<Locale> streamAllAvailableLocales() {
        return Arrays.stream(getAllAvailableLocales());
    }

    public static Locale[] getAllAvailableLocales() {
        String names = availableNames();
        Locale[] locales = new Locale[(int) names.chars().filter(c -> c == ' ').count()];
        int at = 0;
        for (int i = 0; i < locales.length; i++) {
            int end = names.indexOf(' ', at);
            int line = names.indexOf('_', at);
            locales[i] = line < 0 || line > end ? Locale.of(names.substring(at, end))
                    : Locale.of(names.substring(at, line), names.substring(line + 1, end));
            at = end + 1;
        }
        return locales;
    }

    /** Names such as <code>en_US</code>, with a space after each. */
    private static native String availableNames();

    @SuppressWarnings("unchecked")
    public <P extends LocaleServiceProvider, S> S getLocalizedObject(
            LocalizedObjectGetter<P, S> getter, Locale locale, String key, Object... parameters) {
        return getter.getObject((P) names, locale, key, parameters);
    }

    @SuppressWarnings("unchecked")
    public <P extends LocaleServiceProvider, S> S getLocalizedObject(
            LocalizedObjectGetter<P, S> getter, Locale locale, Object... parameters) {
        return getter.getObject((P) names, locale, null, parameters);
    }

    @SuppressWarnings("unchecked")
    public <P extends LocaleServiceProvider, S> S getLocalizedObject(
            LocalizedObjectGetter<P, S> getter, Locale locale, Boolean isAvailable, String key, Object... parameters) {
        return getter.getObject((P) names, locale, key, parameters);
    }

    public interface LocalizedObjectGetter<P extends LocaleServiceProvider, S> {
        S getObject(P provider, Locale locale, String key, Object... parameters);
    }
}
