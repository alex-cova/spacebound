// The default locale, charsets and related system properties, and formatting that
// depends on them. The harness runs JVM and native with the same environment.
import java.nio.charset.*;
import java.text.*;
import java.time.*;
import java.time.format.*;
import java.util.*;

public class LocaleCharset {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }

    public static void main(String[] args) throws Exception {
        Locale d = Locale.getDefault();
        p("default", d + " | " + d.toLanguageTag() + " | " + d.getLanguage() + " " + d.getCountry() + " " + d.getVariant() + " " + d.getScript());
        p("display", d.getDisplayName() + " | " + d.getDisplayLanguage() + " | " + d.getDisplayCountry());
        p("format", Locale.getDefault(Locale.Category.FORMAT));
        p("display category", Locale.getDefault(Locale.Category.DISPLAY));
        p("default charset", Charset.defaultCharset().name());
        for (String key : new String[]{"file.encoding", "native.encoding", "stdout.encoding", "stderr.encoding", "sun.jnu.encoding",
                "user.language", "user.country", "user.variant", "user.script", "user.timezone", "line.separator",
                "file.separator", "path.separator", "java.io.tmpdir"}) {
            String v = System.getProperty(key);
            p(key, v == null ? null : v.replace("\n", "\\n"));
        }
        p("number", String.format("%,.2f %d", 1234567.891, 1000000));
        p("NumberFormat", NumberFormat.getInstance().format(-1234567.5) + " " + NumberFormat.getCurrencyInstance().format(12.5) + " " + NumberFormat.getPercentInstance().format(0.25));
        LocalDateTime t = LocalDateTime.of(2024, 3, 5, 14, 7, 9);
        p("date", DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM).format(t) + " | " + DateTimeFormatter.ofPattern("EEEE d MMMM yyyy").format(t));
        p("DateFormat", DateFormat.getDateInstance(DateFormat.FULL).format(new GregorianCalendar(2024, 2, 5).getTime()));
        p("case", "TITLE i".toLowerCase() + " " + "title I".toUpperCase());
        p("non-ascii", "é ß € Ω 中 😀");
        System.out.println(new char[]{'c', 'h', 'a', 'r', 's', ' ', 'é', '€'});
        System.out.write("write é\n".getBytes());
        System.out.flush();
        p("decimal symbols", DecimalFormatSymbols.getInstance().getDecimalSeparator() + "" + DecimalFormatSymbols.getInstance().getGroupingSeparator());
        Locale.setDefault(Locale.GERMANY);
        p("after setDefault", Locale.getDefault() + " " + String.format("%,.2f", 1234.5) + " " + Locale.getDefault().getDisplayCountry());
        Locale.setDefault(Locale.FRANCE);
        p("french", String.format("%,.1f", 98765.4) + " " + DateTimeFormatter.ofPattern("MMMM").format(t));
        p("time zone", TimeZone.getDefault().getID() + " " + ZoneId.systemDefault());
    }
}
