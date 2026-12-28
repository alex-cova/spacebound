import java.text.DateFormat;
import java.text.DateFormatSymbols;
import java.text.DecimalFormatSymbols;
import java.text.NumberFormat;
import java.text.SimpleDateFormat;
import java.time.DayOfWeek;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.Month;
import java.time.ZoneId;
import java.time.ZonedDateTime;
import java.time.chrono.IsoChronology;
import java.time.format.DateTimeFormatter;
import java.time.format.DateTimeFormatterBuilder;
import java.time.format.FormatStyle;
import java.time.format.TextStyle;
import java.time.temporal.WeekFields;
import java.util.Arrays;
import java.util.Calendar;
import java.util.Comparator;
import java.util.Currency;
import java.util.Date;
import java.util.List;
import java.util.Locale;
import java.util.TimeZone;
import java.util.stream.Stream;

/**
 * Numbers, dates, zones and names in every locale of the JDK, and in some that it doesn't know. A
 * locale prints a hash of its texts, or the texts themselves if it is an argument.
 */
public class AllLanguages {
    private static final List<String> OTHERS =
            List.of("", "xx", "xx-PL", "tlh", "pl-US", "zh-Hant", "zh-Hans-DE", "sr-Latn-XX", "ar-EG-u-nu-latn",
                    "hi-IN-u-nu-deva", "de-u-nu-thai", "en-150", "es-BR", "en-US-POSIX", "no", "nb-SJ", "iw", "und-PL");

    /** The JDK has older data for these, and only for some of their texts. */
    private static final List<String> OLDER =
            List.of("ja-JP-u-ca-japanese-x-lvariant-JP", "sr-BA", "sr-CS", "th-TH-u-nu-thai-x-lvariant-TH", "zh-SG");

    public static void main(String[] args) {
        TimeZone.setDefault(TimeZone.getTimeZone("Europe/Warsaw"));
        if (args.length > 0) {
            Stream.of(args).map(Locale::forLanguageTag).forEach(locale -> System.out.println(texts(locale)));
            return;
        }
        Locale[] all = Locale.getAvailableLocales();
        System.out.println(all.length + " locales");
        Stream.concat(Arrays.stream(all).map(Locale::toLanguageTag).sorted(Comparator.naturalOrder()), OTHERS.stream())
                .filter(tag -> !OLDER.contains(tag))
                .forEach(tag -> System.out.println(tag + " " + Integer.toHexString(texts(Locale.forLanguageTag(tag)).hashCode())));
    }

    static String texts(Locale locale) {
        var text = new StringBuilder(locale.toLanguageTag() + "\n");
        numbers(locale, text);
        dates(locale, text);
        names(locale, text);
        return text.toString();
    }

    static void numbers(Locale locale, StringBuilder text) {
        add(text, "integer", NumberFormat.getInstance(locale).format(-1234567));
        add(text, "decimal", NumberFormat.getInstance(locale).format(9876543.215));
        add(text, "percent", NumberFormat.getPercentInstance(locale).format(-0.256));
        NumberFormat money = NumberFormat.getCurrencyInstance(locale);
        add(text, "money", money.format(-1234.5));
        for (String code : List.of("USD", "EUR", "PLN", "JPY", "INR")) {
            money.setCurrency(Currency.getInstance(code));
            add(text, code, money.format(1234.5));
        }
        var symbols = DecimalFormatSymbols.getInstance(locale);
        add(text, "symbols", symbols.getZeroDigit() + "" + symbols.getMinusSign() + symbols.getPercent() + symbols.getPerMill()
                + symbols.getInfinity() + symbols.getNaN() + symbols.getExponentSeparator() + symbols.getMonetaryDecimalSeparator());
        var shortForm = NumberFormat.getCompactNumberInstance(locale, NumberFormat.Style.SHORT);
        var longForm = NumberFormat.getCompactNumberInstance(locale, NumberFormat.Style.LONG);
        for (long number : new long[] {1, 999, 1000, 2000, 5_000_000, -12_345_678_901L}) {
            add(text, "compact", shortForm.format(number) + " " + longForm.format(number));
        }
        add(text, "format", String.format(locale, "%,d %.2f %e %08d %tY-%<tm-%<td %<tA %<tB", -1234567, 1234.5, 0.00012, 42,
                LocalDate.of(2026, 3, 4)));
    }

    static void dates(Locale locale, StringBuilder text) {
        var date = ZonedDateTime.of(LocalDateTime.of(2026, 3, 4, 17, 8, 9), ZoneId.of("Europe/Warsaw"));
        for (FormatStyle style : FormatStyle.values()) {
            add(text, "date " + style, DateTimeFormatter.ofLocalizedDate(style).localizedBy(locale).format(date));
            add(text, "time " + style, DateTimeFormatter.ofLocalizedTime(style).withLocale(locale).format(date));
            add(text, "both " + style, DateTimeFormatter.ofLocalizedDateTime(style).withLocale(locale).format(date));
        }
        add(text, "skeleton", DateTimeFormatter.ofLocalizedPattern("yMMMd").withLocale(locale).format(date));
        add(text, "pattern", DateTimeFormatter.ofPattern("EEEE d MMMM LLLL yyyy G QQQ a zzzz z B", locale).format(date));
        add(text, "pattern", DateTimeFormatterBuilder.getLocalizedDateTimePattern(
                FormatStyle.LONG, FormatStyle.SHORT, IsoChronology.INSTANCE, locale));
        for (Month month : Month.values()) {
            for (TextStyle style : TextStyle.values()) {
                add(text, "month", month.getDisplayName(style, locale));
            }
        }
        for (DayOfWeek day : DayOfWeek.values()) {
            add(text, "day", day.getDisplayName(TextStyle.FULL, locale) + day.getDisplayName(TextStyle.NARROW_STANDALONE, locale));
        }
        add(text, "week", WeekFields.of(locale));
        add(text, "week", Calendar.getInstance(TimeZone.getDefault(), locale).getFirstDayOfWeek());
        var instant = new Date(1772640489000L);
        add(text, "old", DateFormat.getDateTimeInstance(DateFormat.FULL, DateFormat.FULL, locale).format(instant));
        add(text, "old", new SimpleDateFormat("EEE, d MMM yyyy HH:mm:ss Z", locale).format(instant));
        var old = DateFormatSymbols.getInstance(locale);
        add(text, "old", Arrays.toString(old.getEras()) + Arrays.toString(old.getAmPmStrings()) + Arrays.toString(old.getShortWeekdays()));
        for (String zone : List.of("Europe/Warsaw", "America/New_York", "Asia/Kolkata", "UTC", "Africa/Cairo", "America/Sao_Paulo")) {
            for (TextStyle style : List.of(TextStyle.FULL, TextStyle.SHORT)) {
                add(text, zone, ZoneId.of(zone).getDisplayName(style, locale));
            }
            add(text, zone, TimeZone.getTimeZone(zone).getDisplayName(true, TimeZone.LONG, locale));
        }
    }

    static void names(Locale locale, StringBuilder text) {
        for (String tag : List.of("pl-PL", "zh-Hant-TW", "sr-Latn-RS", "en-GB", "ar-EG", "xx-ZZ")) {
            add(text, tag, Locale.forLanguageTag(tag).getDisplayName(locale));
        }
        add(text, "own", locale.getDisplayLanguage(locale) + " " + locale.getDisplayCountry(locale) + " " + locale.getDisplayScript(locale));
        for (String code : List.of("USD", "PLN", "JPY", "XAF")) {
            add(text, code, Currency.getInstance(code).getDisplayName(locale) + " " + Currency.getInstance(code).getSymbol(locale));
        }
    }

    private static void add(StringBuilder text, String title, Object value) {
        text.append(title).append(": ").append(value).append('\n');
    }
}
