import java.time.*;
import java.time.format.*;
import java.util.Locale;

/** The patterns of a locale, which JDK 27 gets from another provider than earlier JDKs. */
public class LocalizedDates {
    public static void main(String[] args) {
        LocalDateTime t = LocalDateTime.of(2026, 3, 9, 14, 5, 7);
        for (Locale locale : new Locale[] {Locale.US, Locale.GERMANY, Locale.FRANCE, Locale.JAPAN}) {
            for (FormatStyle style : new FormatStyle[] {FormatStyle.SHORT, FormatStyle.MEDIUM}) {
                System.out.println(DateTimeFormatter.ofLocalizedDateTime(style).withLocale(locale).format(t));
            }
            System.out.println(DateTimeFormatter.ofLocalizedDate(FormatStyle.LONG).withLocale(locale).format(t));
            System.out.println(DateTimeFormatter.ofLocalizedPattern("yMMMd").withLocale(locale).format(t));
        }
    }
}
