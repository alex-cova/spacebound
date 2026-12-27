import java.text.DateFormat;
import java.text.DateFormatSymbols;
import java.text.DecimalFormatSymbols;
import java.text.NumberFormat;
import java.text.SimpleDateFormat;
import java.util.Arrays;
import java.util.Calendar;
import java.util.Date;
import java.util.Locale;
import java.util.TimeZone;
import sun.util.locale.provider.HostLocaleProviderAdapterImpl;

/** The host locale adapter's display strings, symbols, patterns and calendar data. */
public class HostLocale {
    static String array(String[] values) {
        return values == null ? "null" : Arrays.toString(values);
    }

    public static void main(String[] args) {
        TimeZone.setDefault(TimeZone.getTimeZone("UTC"));
        Locale locale = Locale.getDefault();
        System.out.println("locale=" + locale);
        var names = HostLocaleProviderAdapterImpl.getLocaleNameProvider();
        System.out.println("available=" + array(Arrays.stream(names.getAvailableLocales()).map(Locale::toString).toArray(String[]::new)));
        System.out.println("language=" + names.getDisplayLanguage("fr", locale) + "|"
                + names.getDisplayLanguage("en", locale) + "|" + names.getDisplayLanguage("ja", locale));
        System.out.println("country=" + names.getDisplayCountry("FR", locale) + "|"
                + names.getDisplayCountry("US", locale) + "|" + names.getDisplayCountry("JP", locale));
        System.out.println("script=" + names.getDisplayScript("Latn", locale) + "|"
                + names.getDisplayScript("Hant", locale));
        System.out.println("variant=" + names.getDisplayVariant("POSIX", locale));
        var currency = HostLocaleProviderAdapterImpl.getCurrencyNameProvider();
        System.out.println("currency=" + currency.getDisplayName("USD", locale) + "|"
                + currency.getDisplayName("EUR", locale) + "|" + currency.getSymbol("USD", locale) + "|"
                + currency.getSymbol("EUR", locale));
        var zones = HostLocaleProviderAdapterImpl.getTimeZoneNameProvider();
        String[] zoneIds = {"America/New_York", "Europe/Paris", "Asia/Tokyo", "UTC"};
        for (String id : zoneIds) {
            System.out.println("zone " + id + " " + zones.getDisplayName(id, false, 1, locale) + "|"
                    + zones.getDisplayName(id, false, 0, locale) + "|" + zones.getDisplayName(id, true, 1, locale)
                    + "|" + zones.getDisplayName(id, true, 0, locale));
        }
        var calendar = HostLocaleProviderAdapterImpl.getCalendarDataProvider();
        System.out.println("calendar=" + calendar.getFirstDayOfWeek(locale) + " "
                + calendar.getMinimalDaysInFirstWeek(locale));
        var calendarNames = HostLocaleProviderAdapterImpl.getCalendarNameProvider();
        for (int field : new int[] {Calendar.ERA, Calendar.DAY_OF_WEEK, Calendar.AM_PM}) {
            for (int style = 0; style <= 3; style++) {
                System.out.println("calendarName " + field + " " + style + " "
                        + calendarNames.getDisplayName("gregory", field, 0, style, locale) + " "
                        + calendarNames.getDisplayName("gregory", field, 1, style, locale));
            }
            System.out.println("calendarNames " + field + " " + calendarNames.getDisplayNames("gregory", field, 1, locale));
        }
        var symbols = HostLocaleProviderAdapterImpl.getDateFormatSymbolsProvider().getInstance(locale);
        System.out.println("amPm=" + array(symbols.getAmPmStrings()));
        System.out.println("eras=" + array(symbols.getEras()));
        System.out.println("months=" + array(symbols.getMonths()));
        System.out.println("shortMonths=" + array(symbols.getShortMonths()));
        System.out.println("weekdays=" + array(symbols.getWeekdays()));
        System.out.println("shortWeekdays=" + array(symbols.getShortWeekdays()));
        var decimals = HostLocaleProviderAdapterImpl.getDecimalFormatSymbolsProvider().getInstance(locale);
        System.out.println("decimal=" + decimals.getDecimalSeparator() + " " + decimals.getGroupingSeparator() + " "
                + decimals.getMinusSign() + " " + decimals.getZeroDigit() + " " + decimals.getPerMill() + " "
                + decimals.getPercent() + " " + decimals.getInfinity() + " " + decimals.getNaN() + " "
                + decimals.getCurrencySymbol() + " " + decimals.getInternationalCurrencySymbol() + " "
                + decimals.getMonetaryDecimalSeparator() + " " + decimals.getExponentSeparator());
        Date when = new Date(0);
        var dates = HostLocaleProviderAdapterImpl.getDateFormatProvider();
        for (int style = 0; style <= 3; style++) {
            DateFormat date = dates.getDateInstance(style, locale);
            DateFormat time = dates.getTimeInstance(style, locale);
            DateFormat both = dates.getDateTimeInstance(style, style, locale);
            System.out.println("dateFormat " + style + " " + ((SimpleDateFormat) date).toPattern() + " "
                    + date.format(when) + " | " + ((SimpleDateFormat) time).toPattern() + " " + time.format(when) + " | "
                    + ((SimpleDateFormat) both).toPattern() + " " + both.format(when));
        }
        var numbers = HostLocaleProviderAdapterImpl.getNumberFormatProvider();
        NumberFormat number = numbers.getNumberInstance(locale);
        NumberFormat currencyFormat = numbers.getCurrencyInstance(locale);
        NumberFormat integer = numbers.getIntegerInstance(locale);
        NumberFormat percent = numbers.getPercentInstance(locale);
        System.out.println("numbers=" + number.format(1234567.891) + "|" + currencyFormat.format(1234.5) + "|"
                + integer.format(1234.9) + "|" + percent.format(0.125));
        var javaTime = HostLocaleProviderAdapterImpl.getJavaTimeDateTimePatternProvider();
        System.out.println("javaTime=" + javaTime.getJavaTimeDateTimePattern(1, 1, "gregorian", locale) + " "
                + javaTime.isSupportedLocale(locale));
        System.out.println("calendarProvider="
                + HostLocaleProviderAdapterImpl.getCalendarProvider().getInstance(TimeZone.getTimeZone("UTC"), locale)
                        .getCalendarType());
    }
}
