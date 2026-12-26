import java.text.DateFormat;
import java.text.DateFormatSymbols;
import java.text.MessageFormat;
import java.text.ParsePosition;
import java.text.SimpleDateFormat;
import java.time.DateTimeException;
import java.time.DayOfWeek;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.LocalTime;
import java.time.Month;
import java.time.OffsetDateTime;
import java.time.ZoneId;
import java.time.ZonedDateTime;
import java.time.chrono.HijrahDate;
import java.time.chrono.JapaneseDate;
import java.time.chrono.ThaiBuddhistDate;
import java.time.format.DateTimeFormatter;
import java.time.format.DateTimeFormatterBuilder;
import java.time.format.FormatStyle;
import java.time.format.ResolverStyle;
import java.time.format.TextStyle;
import java.time.temporal.ChronoField;
import java.time.temporal.IsoFields;
import java.time.temporal.WeekFields;
import java.util.Arrays;
import java.util.Calendar;
import java.util.Date;
import java.util.List;
import java.util.Locale;
import java.util.TimeZone;
import java.util.TreeMap;
import java.util.concurrent.Callable;

/** Dates as text, both ways, in each language that has names for them. */
public class DateFormats {
    static final List<String> LANGUAGES =
            List.of("en", "es", "fr", "de", "it", "pt", "ja", "ko", "zh");
    static final ZonedDateTime WINTER =
            LocalDateTime.of(2025, 12, 25, 21, 5, 9, 70_000_000)
                    .atZone(ZoneId.of("America/Mexico_City"));
    static final ZonedDateTime SUMMER =
            LocalDateTime.of(2024, 7, 1, 4, 30).atZone(ZoneId.of("Europe/Paris"));

    public static void main(String[] args) {
        TimeZone.setDefault(TimeZone.getTimeZone("America/New_York"));
        now();
        standard();
        patterns();
        parsing();
        languages();
        countries();
        zones();
        calendars();
        olderClasses();
        formatter();
    }

    /** Prints what an action gives or throws. Other characters than ASCII are escaped. */
    static void print(Callable<?> action) {
        String text;
        try {
            text = String.valueOf(action.call());
        } catch (Exception e) {
            text = e.toString();
        }
        var line = new StringBuilder();
        for (char c : text.toCharArray()) {
            if (c < 0x7F) {
                line.append(c);
            } else {
                line.append(String.format("\\u%04x", (int) c));
            }
        }
        System.out.println(line);
    }

    static void now() {
        Instant start = Instant.now();
        print(() -> !Instant.now().isBefore(start));
        print(() -> Duration.between(start, new Date().toInstant()).abs().toMinutes());
        print(() -> LocalDate.now().getYear() == LocalDateTime.now().getYear());
        print(() -> Instant.parse(start.toString()).equals(start));
        print(() -> OffsetDateTime.now().toLocalDate().isAfter(LocalDate.of(2024, 1, 1)));
    }

    static void standard() {
        print(() -> Instant.ofEpochSecond(1766719800L, 123_000_000));
        print(() -> Instant.EPOCH + " " + Instant.MIN + " " + Instant.MAX);
        for (DateTimeFormatter format :
                List.of(
                        DateTimeFormatter.ISO_DATE_TIME,
                        DateTimeFormatter.ISO_OFFSET_DATE_TIME,
                        DateTimeFormatter.ISO_INSTANT,
                        DateTimeFormatter.ISO_WEEK_DATE,
                        DateTimeFormatter.ISO_ORDINAL_DATE,
                        DateTimeFormatter.BASIC_ISO_DATE,
                        DateTimeFormatter.RFC_1123_DATE_TIME)) {
            print(() -> format.format(WINTER) + " " + format.format(SUMMER));
            print(() -> format);
        }
    }

    static void patterns() {
        for (String pattern :
                List.of(
                        "dd/MM/yyyy HH:mm:ss",
                        "EEEE, d MMMM uuuu",
                        "EEE d MMM yy, h:mm a",
                        "hh 'o''clock' a, zzzz",
                        "yyyy-MM-dd'T'HH:mm:ss.SSSXXX",
                        "G GGGG GGGGG QQQ QQQQ q w W e c Y D n N A",
                        "VV z v vvvv O OOOO x xx xxx X XX XXX Z ZZZZ ZZZZZ",
                        "EEEEE MMMMM LLLL ccc B BBBB ppppH",
                        "yyyy bbb",
                        "HH:mm '")) {
            print(() -> WINTER.format(DateTimeFormatter.ofPattern(pattern, Locale.US)));
            print(() -> SUMMER.format(DateTimeFormatter.ofPattern(pattern, Locale.UK)));
        }
        print(() -> LocalDate.of(2024, 5, 6).format(DateTimeFormatter.ofPattern("HH:mm")));
        print(() -> WeekFields.of(Locale.FRANCE) + " " + SUMMER.get(IsoFields.QUARTER_OF_YEAR));
    }

    static void parsing() {
        print(() -> LocalDate.parse("2024-02-30"));
        print(() -> LocalTime.parse("25:00"));
        print(() -> LocalDate.parse("nope"));
        print(() -> LocalDateTime.parse("2024-01-02T03:04"));
        print(() -> ZonedDateTime.parse("2024-07-01T10:00+02:00[Europe/Paris]"));
        print(() -> OffsetDateTime.parse("2024-07-01T10:00Z"));
        print(
                () ->
                        ZonedDateTime.parse(
                                "Mon, 1 Jul 2024 10:00:00 GMT",
                                DateTimeFormatter.RFC_1123_DATE_TIME));
        var strict =
                DateTimeFormatter.ofPattern("dd/MM/uuuu").withResolverStyle(ResolverStyle.STRICT);
        print(() -> LocalDate.parse("31/12/2024", strict));
        print(() -> LocalDate.parse("31/11/2024", strict));
        var optional =
                new DateTimeFormatterBuilder()
                        .appendPattern("yyyy[-MM[-dd]]")
                        .parseDefaulting(ChronoField.MONTH_OF_YEAR, 1)
                        .parseDefaulting(ChronoField.DAY_OF_MONTH, 1)
                        .toFormatter();
        print(() -> optional.parse("2024", LocalDate::from));
        print(() -> optional.parse("2024-03", LocalDate::from));
        for (String zone : List.of("PST", "CET", "America/Lima", "UTC")) {
            var format = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm z", Locale.US);
            print(() -> ZonedDateTime.parse("2024-07-01 10:00 " + zone, format));
        }
    }

    static void languages() {
        for (String language : LANGUAGES) {
            Locale locale = Locale.of(language);
            for (ZonedDateTime date : List.of(WINTER, SUMMER)) {
                print(
                        () ->
                                date.format(
                                        DateTimeFormatter.ofPattern(
                                                "EEEE d MMMM yyyy G, LLLL ccc h:mm a B zzzz z",
                                                locale)));
                for (FormatStyle style : FormatStyle.values()) {
                    print(
                            () ->
                                    date.format(
                                            DateTimeFormatter.ofLocalizedDateTime(style, style)
                                                    .withLocale(locale)));
                }
                print(
                        () ->
                                date.format(
                                        DateTimeFormatter.ofLocalizedPattern("yMMMEd")
                                                .withLocale(locale)));
            }
            print(
                    () ->
                            DayOfWeek.MONDAY.getDisplayName(TextStyle.SHORT, locale)
                                    + Month.MAY.getDisplayName(TextStyle.FULL_STANDALONE, locale)
                                    + WINTER.getZone().getDisplayName(TextStyle.FULL, locale));
            var format = DateTimeFormatter.ofPattern("d MMMM uuuu EEEE", locale);
            print(() -> LocalDate.parse(WINTER.format(format), format));
        }
    }

    /** A few countries that differ from the rest of their language. */
    static void countries() {
        for (Locale locale :
                List.of(
                        Locale.UK,
                        Locale.of("en", "IN"),
                        Locale.of("en", "ZZ"),
                        Locale.of("es", "MX"),
                        Locale.of("es", "AR"),
                        Locale.CANADA_FRENCH,
                        Locale.of("de", "AT"),
                        Locale.of("pt", "PT"),
                        Locale.of("pt", "FR"),
                        Locale.TAIWAN,
                        Locale.ROOT)) {
            for (FormatStyle style : FormatStyle.values()) {
                print(
                        () ->
                                locale
                                        + " "
                                        + SUMMER.format(
                                                DateTimeFormatter.ofLocalizedDateTime(style, style)
                                                        .withLocale(locale)));
            }
            print(() -> String.format(locale, "%,.2f", 1234567.891));
        }
    }

    static void zones() {
        for (Locale locale : List.of(Locale.US, Locale.UK, Locale.of("es", "MX"), Locale.JAPAN)) {
            var format = DateTimeFormatter.ofPattern("zzzz|z|vvvv|v|O|xxx", locale);
            for (String id :
                    List.of(
                            "UTC",
                            "Etc/GMT+3",
                            "Africa/Nairobi",
                            "America/Denver",
                            "America/Tijuana",
                            "Asia/Kolkata",
                            "Asia/Tokyo",
                            "Australia/Sydney",
                            "Europe/Dublin",
                            "Europe/London",
                            "Pacific/Honolulu")) {
                ZoneId zone = ZoneId.of(id);
                print(
                        () ->
                                format.format(WINTER.withZoneSameInstant(zone))
                                        + " "
                                        + format.format(SUMMER.withZoneSameInstant(zone))
                                        + " "
                                        + TimeZone.getTimeZone(id)
                                                .getDisplayName(true, TimeZone.LONG, locale));
            }
        }
    }

    static void calendars() {
        print(() -> HijrahDate.from(WINTER));
        print(
                () ->
                        JapaneseDate.from(WINTER)
                                .format(DateTimeFormatter.ofPattern("GGGG y M d", Locale.US)));
        print(
                () ->
                        ThaiBuddhistDate.from(WINTER)
                                .format(
                                        DateTimeFormatter.ofLocalizedDate(FormatStyle.FULL)
                                                .withLocale(Locale.US)));
    }

    static void olderClasses() {
        Date date = Date.from(WINTER.toInstant());
        for (String language : LANGUAGES) {
            Locale locale = Locale.of(language);
            print(
                    () ->
                            new SimpleDateFormat(
                                            "EEEE d MMMM yyyy HH:mm:ss.SSS zzzz z Z XXX G", locale)
                                    .format(date));
            for (int style = DateFormat.FULL; style <= DateFormat.SHORT; style++) {
                var format = DateFormat.getDateTimeInstance(style, style, locale);
                print(() -> format.format(date));
                print(() -> format.parse(format.format(date)).getTime());
            }
            var symbols = DateFormatSymbols.getInstance(locale);
            print(() -> Arrays.toString(symbols.getShortMonths()));
            print(() -> Arrays.toString(symbols.getWeekdays()) + symbols.getAmPmStrings()[1]);
            print(
                    () -> {
                        Calendar calendar = Calendar.getInstance(locale);
                        calendar.setTime(date);
                        return calendar.getDisplayName(Calendar.MONTH, Calendar.LONG, locale)
                                + new TreeMap<>(
                                        calendar.getDisplayNames(
                                                Calendar.DAY_OF_WEEK,
                                                Calendar.ALL_STYLES,
                                                locale));
                    });
        }
        print(() -> new SimpleDateFormat("yyyy-MM-dd").parse("2024-05-06"));
        print(() -> new SimpleDateFormat("yyyy-MM-dd").parse("nope"));
        print(() -> new SimpleDateFormat("yyyy-MM-dd HH:mm z").parse("2024-05-06 10:00 PST"));
        print(() -> new SimpleDateFormat("yyyy-MM-dd HH:mm Z").parse("2024-05-06 10:00 +0530"));
        print(() -> new SimpleDateFormat("jj"));
        print(() -> new SimpleDateFormat("dd").parse("x7", new ParsePosition(1)));
        print(
                () -> {
                    var format = new SimpleDateFormat("dd/MM/yy");
                    format.setLenient(false);
                    return format.parse("32/01/24");
                });
        print(() -> new SimpleDateFormat().toPattern() + DateFormat.getInstance().format(date));
        print(() -> date + " " + date.toGMTString() + " " + date.toLocaleString());
        print(
                () ->
                        MessageFormat.format(
                                "{0,date} {0,time} {0,date,short} {0,date,yyyy/MM} {0}", date));
    }

    static void formatter() {
        Date date = Date.from(SUMMER.toInstant());
        for (Locale locale : List.of(Locale.US, Locale.of("es", "MX"), Locale.GERMANY)) {
            print(() -> String.format(locale, "%tc | %<tF %<tT | %<tA %<tB %<td %<tY", date));
            print(() -> String.format(locale, "%ta %<tb %<tp %<tI %<tM %<tL %<tN %<tz %<tZ", date));
            print(() -> String.format(locale, "%TA %<tD %<tr %<tR %<tj %<te %<ts %<tQ", SUMMER));
        }
        print(() -> String.format("%tF %tT", LocalDate.EPOCH, LocalTime.NOON));
        print(() -> String.format("%tH", LocalDate.EPOCH));
        print(() -> new DateTimeException("a text", null));
    }
}
