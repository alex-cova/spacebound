import java.util.*;
import java.util.regex.*;

public class OpenSystem {
    static void compile(String pattern) {
        try {
            Pattern.compile(pattern);
        } catch (PatternSyntaxException e) {
            System.out.println(e.getDescription() + " | " + e.getIndex() + " | " + e.getPattern());
            System.out.println(e.getMessage());
        }
    }

    public static void main(String[] args) {
        compile("a(b");
        compile("[a-");
        compile("x{2,1}");
        System.out.println(new PatternSyntaxException("mine", "a*", 1).getMessage());
        try { "x".split("(") ; } catch (IllegalArgumentException e) { System.out.println(e.getClass().getName()); }

        Runtime.Version version = Runtime.version();
        System.out.println(version.feature() + " " + (version.compareTo(Runtime.Version.parse("17.0.1")) > 0)
                + " " + version.equals(Runtime.version()) + " " + Runtime.Version.parse("21.0.1+12-LTS").build().get());
        System.out.println(version.toString().equals(System.getProperty("java.runtime.version")));
        for (Runnable load : new Runnable[] {
            () -> System.loadLibrary("none-such"), () -> System.load("relative.so"), () -> Runtime.getRuntime().loadLibrary("a/b")
        }) {
            try { load.run(); } catch (UnsatisfiedLinkError e) { System.out.println(e.getMessage().replaceAll("path: .*|path \\(.*", "path")); }
        }
        System.out.println(System.mapLibraryName("z").startsWith("libz."));
        System.out.println(System.console() == null);

        List<Locale.LanguageRange> ranges = Locale.LanguageRange.parse("fr-CA,fr;q=0.8,en;q=0.5,*;q=0.1");
        System.out.println(ranges);
        System.out.println(ranges.get(1).getWeight() + " " + ranges.get(0).getRange() + " " + new Locale.LanguageRange("de", 0.25));
        System.out.println(Locale.lookup(ranges, List.of(Locale.GERMAN, Locale.ENGLISH, Locale.FRENCH)));
        System.out.println(Locale.filter(ranges, List.of(Locale.GERMAN, Locale.ENGLISH, Locale.CANADA_FRENCH)));
    }
}
