import java.util.Formatter;
import java.util.GregorianCalendar;
import java.util.Locale;
import java.util.function.BiConsumer;
import java.util.function.BiFunction;

/**
 * Only constant format strings, so the program has no code for dates.
 */
public class FormatArguments {
    static String format(String format, Object... arguments) {
        return format.formatted(arguments);
    }

    public static void main(String[] args) {
        System.out.println(String.format("%.2f %s %d", 1.5, "text", 42));
        System.out.println(format("%x", 255));
        System.out.printf("%5d|%n", 42);
        System.out.format("%-5s|%n", "a");
        StringBuilder text = new StringBuilder();
        new Formatter(text, Locale.US).format("%05.1f", 3.14).format("%,d", 1234567);
        System.out.println(text);
    }
}

/** Each of these passes a format for a date in a way that a search for constants can miss. */
class FormatByReference {
    public static void main(String[] args) {
        System.out.println(String.format("%s", 1));
        BiFunction<String, Object[], String> format = String::format;
        System.out.println(format.apply("%tF", new Object[] {new GregorianCalendar(2024, 1, 3)}));
    }
}

class FormatByInterface {
    interface Log {
        void log(String format, Object... arguments);
    }

    static class Printer implements Log {
        public void log(String format, Object... arguments) {
            System.out.println(String.format(format, arguments));
        }
    }

    public static void main(String[] args) {
        new Printer().log("%d", 5);
        Log log = new Printer();
        log.log("%tY %<tB", new GregorianCalendar(2024, 1, 3));
    }
}

class FormatInField {
    final String format;

    FormatInField(String format) {
        this.format = format;
    }

    String of(Object... arguments) {
        return String.format(Locale.US, format, arguments);
    }

    public static void main(String[] args) {
        System.out.println(new FormatInField("%,d").of(1234567));
        System.out.println(new FormatInField("%tF").of(new GregorianCalendar(2024, 1, 3)));
    }
}

class FormatInLambda {
    static void accept(BiConsumer<String, Object> consumer) {
        consumer.accept("%tm", new GregorianCalendar(2024, 1, 3));
    }

    static void print(String format, Object argument) {
        System.out.println(String.format(format, argument));
    }

    public static void main(String[] args) {
        print("%s", "text");
        accept(FormatInLambda::print);
        accept((format, argument) -> System.out.println(format.formatted(argument)));
    }
}
