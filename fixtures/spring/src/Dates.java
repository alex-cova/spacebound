import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZonedDateTime;
import java.util.Calendar;
import java.util.Date;
import java.util.GregorianCalendar;
import java.util.Locale;
import java.util.SimpleTimeZone;
import java.util.TimeZone;

/** Dates, calendars and time zones, with the zone data of the JDK. */
public class Dates {
    public static void main(String[] args) {
        zones();
        dates();
        calendars();
    }

    static void zones() {
        for (String id :
                new String[] {
                    "Europe/Paris", "America/Mexico_City", "Asia/Kolkata", "Z", "GMT+2", "EST"
                }) {
            ZoneId zone = ZoneId.of(id, ZoneId.SHORT_IDS);
            var summer = LocalDateTime.of(2024, 7, 1, 12, 0).atZone(zone);
            System.out.println(
                    summer
                            + " "
                            + summer.withMonth(1).toOffsetDateTime()
                            + " "
                            + zone.getRules().isDaylightSavings(summer.toInstant()));
        }
        try {
            ZoneId.of("Europe/Nowhere");
        } catch (RuntimeException e) {
            System.out.println(e);
        }
        var gap = LocalDateTime.of(2024, 3, 31, 2, 30).atZone(ZoneId.of("Europe/Paris"));
        System.out.println(gap + " " + gap.plusMonths(7).minusDays(4).withLaterOffsetAtOverlap());
        for (String id :
                new String[] {
                    "Europe/London", "America/New_York", "Asia/Tokyo", "GMT-03:30", "Nowhere", "PST"
                }) {
            TimeZone zone = TimeZone.getTimeZone(id);
            Date summer = new Date(1720000000000L);
            System.out.println(
                    zone.getID()
                            + " "
                            + zone.getRawOffset()
                            + " "
                            + zone.getOffset(summer.getTime())
                            + " "
                            + zone.inDaylightTime(summer)
                            + " "
                            + zone.useDaylightTime()
                            + " "
                            + zone.toZoneId()
                            + " "
                            + zone.getDisplayName(true, TimeZone.SHORT, Locale.US)
                            + " "
                            + zone.getDisplayName(Locale.US));
        }
        TimeZone.setDefault(TimeZone.getTimeZone("America/Mexico_City"));
        System.out.println(
                ZoneId.systemDefault()
                        + " "
                        + TimeZone.getDefault().getID()
                        + " "
                        + TimeZone.getAvailableIDs().length
                        + " "
                        + TimeZone.getAvailableIDs(3600000).length);
        var simple =
                new SimpleTimeZone(
                        -28800000,
                        "Pacific",
                        Calendar.APRIL,
                        1,
                        -Calendar.SUNDAY,
                        7200000,
                        Calendar.OCTOBER,
                        -1,
                        Calendar.SUNDAY,
                        7200000,
                        3600000);
        System.out.println(
                simple.getOffset(1720000000000L)
                        + " "
                        + simple.getOffset(1700000000000L)
                        + " "
                        + simple);
    }

    @SuppressWarnings("deprecation")
    static void dates() {
        Date date = new Date(1700000000123L);
        System.out.println(date + " " + date.toGMTString() + " " + date.hashCode());
        System.out.println(date.toInstant().getNano() + " " + Date.from(Instant.ofEpochSecond(-1)));
        System.out.println(
                date.after(new Date(0))
                        + " "
                        + date.compareTo(new Date())
                        + " "
                        + date.equals(date.clone()));
        System.out.println(
                date.getYear()
                        + " "
                        + date.getMonth()
                        + " "
                        + date.getHours()
                        + " "
                        + new Date(124, 1, 30, 25, 0)
                        + " "
                        + Date.parse("Sat, 12 Aug 1995 13:30:00 GMT+0430"));
        System.out.println(
                new Date(-62135769600001L) + " " + (new Date().getTime() > 1700000000000L));
    }

    static void calendars() {
        var calendar = new GregorianCalendar(2024, Calendar.FEBRUARY, 29, 10, 15, 30);
        System.out.println(
                calendar.getTime()
                        + " "
                        + calendar.isLeapYear(2024)
                        + " "
                        + calendar.getActualMaximum(Calendar.DAY_OF_MONTH));
        calendar.add(Calendar.YEAR, 1);
        calendar.roll(Calendar.HOUR_OF_DAY, 20);
        System.out.println(
                calendar.getTime()
                        + " "
                        + calendar.get(Calendar.DAY_OF_WEEK)
                        + " "
                        + calendar.get(Calendar.WEEK_OF_YEAR)
                        + " "
                        + calendar.get(Calendar.DAY_OF_YEAR));
        for (Locale locale : new Locale[] {Locale.US, Locale.FRANCE, Locale.ROOT, Locale.JAPAN}) {
            Calendar first = Calendar.getInstance(TimeZone.getTimeZone("UTC"), locale);
            first.setTimeInMillis(1704067200000L);
            System.out.println(
                    first.getFirstDayOfWeek()
                            + " "
                            + first.getMinimalDaysInFirstWeek()
                            + " "
                            + first.get(Calendar.WEEK_OF_YEAR)
                            + " "
                            + first.getClass().getName());
        }
        var from =
                GregorianCalendar.from(
                        ZonedDateTime.of(2024, 5, 6, 7, 8, 9, 0, ZoneId.of("Asia/Tokyo")));
        System.out.println(
                from.toZonedDateTime()
                        + " "
                        + from.getTimeZone().getID()
                        + " "
                        + from.equals(from.clone()));
    }
}
