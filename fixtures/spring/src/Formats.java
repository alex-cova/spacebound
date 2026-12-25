import java.util.ArrayList;
import java.util.Formattable;
import java.util.Formatter;
import java.util.IllegalFormatException;
import java.util.List;
import java.util.Locale;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** String.format and String.formatted, which run the JDK's own Formatter. */
public class Formats {
    enum Color { RED }

    record Point(int x, int y) {}

    static class Named implements Formattable {
        public void formatTo(Formatter out, int flags, int width, int precision) {
            out.format("named(%d, %d, %d)", flags, width, precision);
        }
    }

    static class Refuses {
        @Override public String toString() { throw new IllegalStateException("no text"); }
    }

    // The format is a parameter, so no caller's constant decides what runs.
    static void show(String format, Object... arguments) {
        String text;
        try {
            text = String.format(format, arguments);
        } catch (IllegalFormatException e) {
            text = e.getClass().getName() + ": " + e.getMessage();
        } catch (RuntimeException e) {
            text = "other " + e;
        }
        System.out.println(format.trim() + " -> [" + text + "]");
        try {
            System.out.println(text.equals(format.formatted(arguments)));
        } catch (RuntimeException e) {
            System.out.println("formatted threw " + e);
        }
    }

    public static void main(String[] args) {
        show("plain");
        show("%s|%S|%10s|%-10s|%.3s|%-8.2s|", "abc", "abc", "abc", "abc", "abcdef", "xyz");
        show("%s %s %s %s", 1, 2.5, null, Color.RED);
        show("%s %s", new Point(1, 2), List.of("a", "b"));
        show("%2$s %1$s %<s %s", "a", "b");
        show("%d %5d|%-5d|%05d|%+d|%(d|% d|%,d", 42, 42, 42, 42, 42, -42, 42, 1234567);
        show("%d %d %d %d", (byte) -1, (short) 7, Long.MIN_VALUE, Integer.MIN_VALUE);
        show("%x %X %#x %o %#o %08x", 255, 255, 255, 8, 8, -1);
        show("%x %x %o", (byte) -1, Long.MAX_VALUE, (short) -1);
        show("%f %.2f %10.3f|%-10.1f|%010.2f|%+.1f|%,.2f|%(.1f", 1.5, 2.345, 3.14159, 2.25, -3.5, 1.0, 1234567.891, -1.25);
        show("%f %.0f %#.0f %f %f", 1.5f, 2.5, 3.0, Double.NaN, Double.NEGATIVE_INFINITY);
        show("%e %.3e %E %g %.3g %g %g", 12345.678, 0.00012, 1e100, 0.0001, 123456.0, 1e-10, 0.0);
        show("%a %a %.3a %A", 1.0, -0.1, 3.14159, 255.5);
        show("%c %C %c %c|%4c|%-4c|", 'a', 'b', 0x41, (byte) 65, 'x', 'y');
        show("%b %B %b %b %.2b", true, false, null, "x", true);
        show("%h %H %h", "hello", "hello", null);
        show("100%% %5%|%-5%|%n");
        show("%s %-6s|", new Named(), new Named());
        show("%s", (Object) null);
        String wide = String.format("\u00e9 %s %5s %c|", "\u00f1", "\u65e5\u672c", 0x1F600);
        System.out.println(wide.length() + " " + wide.hashCode());

        show("%d", "x");
        show("%s %s", "only one");
        show("%q", 1);
        show("%");
        show("%5");
        show("%-d", 1);
        show("%--5d", 1);
        show("%+s", "x");
        show("%.2d", 1);
        show("%c", 0x110000);
        show("%<s", 1);
        show("%-05d", 1);
        show("%#d", 1);
        show("%,x", 1);
        show("%s", new Refuses());
        show("%5$s", 1);
        show("%99999999999s", 1);
        try {
            show(null);
        } catch (NullPointerException e) {
            System.out.println("null format");
        }

        System.out.println(String.format(Locale.GERMANY, "%,d %.2f", 1234567, 1.5));
        System.out.println(String.format(Locale.FRANCE, "%.3f", 1.5));
        System.out.println(String.format(Locale.ROOT, "%,.1f %S", 9999.95, "i"));
        System.out.println(String.format((Locale) null, "%,d %.1f", 1000, 0.5));
        System.out.println(Locale.US.equals(Locale.US) + " " + Locale.US.equals(Locale.UK)
            + " " + Locale.US.equals("en_US") + " " + Locale.US.equals(null));

        Formatter formatter = new Formatter();
        formatter.format("%s,", "a").format("%s", "b");
        System.out.println(formatter + " " + formatter.toString().length());
        StringBuilder out = new StringBuilder("> ");
        new Formatter(out).format("%03d", 7);
        System.out.println(out);
        formatter.close();
        try {
            formatter.format("x");
        } catch (RuntimeException e) {
            System.out.println(e);
        }

        Matcher matcher = Pattern.compile("(\\w+)=(\\d+)?(;)?").matcher("a=1;bc=;d=22");
        List<String> found = new ArrayList<>();
        for (int at = 0; matcher.find(at); at = matcher.end()) {
            found.add(matcher.group(1) + "/" + matcher.group(2) + "/" + matcher.start(2) + "/" + matcher.end(3));
        }
        System.out.println(found);
        matcher.find(0);
        try {
            matcher.group(4);
        } catch (IndexOutOfBoundsException e) {
            System.out.println(e.getMessage());
        }
        try {
            matcher.find(99);
        } catch (IndexOutOfBoundsException e) {
            System.out.println(e.getMessage());
        }
    }
}
