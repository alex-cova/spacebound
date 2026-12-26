package sun.util.locale.provider;

import java.util.Locale;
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
        return available();
    }

    private static native Locale[] available();

    @SuppressWarnings("unchecked")
    public <P extends LocaleServiceProvider, S> S getLocalizedObject(
            LocalizedObjectGetter<P, S> getter, Locale locale, String key, Object... parameters) {
        return getter.getObject((P) names, locale, key, parameters);
    }

    public interface LocalizedObjectGetter<P extends LocaleServiceProvider, S> {
        S getObject(P provider, Locale locale, String key, Object... parameters);
    }
}
