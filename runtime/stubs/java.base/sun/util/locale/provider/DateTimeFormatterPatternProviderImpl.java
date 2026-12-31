package sun.util.locale.provider;

import java.time.format.DateTimeFormatterPatternProvider;
import java.util.Locale;
import java.util.Set;

/** JDK 27's class, for the compiler only. See scripts/build-runtime-classes.sh. */
public class DateTimeFormatterPatternProviderImpl extends DateTimeFormatterPatternProvider {
    public DateTimeFormatterPatternProviderImpl(LocaleProviderAdapter.Type type, Set<String> langtags) {}

    @Override
    public Locale[] getAvailableLocales() {
        return null;
    }
}
