package demo;

import java.util.Locale;
import java.util.TreeMap;
import java.util.stream.Collectors;

public class Texts {
    /** Set by the initializer of the class, which the first call runs. */
    private static final String PREFIX = String.join("", "<", "<");

    public static String same(String text) { return text; }
    public static int length(String text) { return text == null ? -1 : text.length(); }
    public static String wrap(String text) { return PREFIX + text + ">>"; }
    public static String join(String a, String b, String c) { return a + "|" + b + "|" + c; }
    public static String upper(String text) { return text.toUpperCase(Locale.ROOT); }
    public static String half(String text) { return text.substring(0, 1); }
    public static String format(String name, double value) { return String.format("%s=%.2f", name, value); }

    /** Collections, streams and lambdas behind a text. */
    public static String words(String text) {
        return java.util.Arrays.stream(text.split("\\s+"))
            .collect(Collectors.groupingBy(w -> w.toLowerCase(Locale.ROOT), TreeMap::new, Collectors.counting()))
            .toString();
    }

    // Words of Swift.
    public static String init(String in) { return "init " + in; }
    public static String func(String error, String self) { return error + self; }
    public static String $dollar(String $a) { return $a; }
}
